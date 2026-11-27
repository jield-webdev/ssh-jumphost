#!/usr/bin/env bash
set -euo pipefail
image=${1:-ssh-jumphost:test}
tmp=$(mktemp -d)
name="jumphost-test-$$"
cleanup() { docker rm -f "$name" >/dev/null 2>&1 || true; rm -rf "$tmp"; }
trap cleanup EXIT
ssh-keygen -q -t ed25519 -N '' -f "$tmp/key"
docker run -d --name "$name" -p 127.0.0.1::2222 -p 127.0.0.1::8080 \
  -e SSH_PUBLIC_KEY="$(cat "$tmp/key.pub")" \
  -e ALLOWED_DESTINATIONS='127.0.0.1:8080' "$image" >/dev/null
ssh_port=$(docker port "$name" 2222/tcp | cut -d: -f2)
http_port=$(docker port "$name" 8080/tcp | cut -d: -f2)
ready=false
for attempt in {1..30}; do
  if curl -fsS "http://127.0.0.1:$http_port" >"$tmp/health" 2>/dev/null; then ready=true; break; fi
  sleep 1
done
[[ "$ready" == true && $(cat "$tmp/health") == ok ]]
# Trust the key read directly from our own temporary container, not a network scan.
docker exec "$name" cat /home/ssh-host-keys/ssh_host_ed25519_key.pub | \
  awk -v host="[127.0.0.1]:$ssh_port" '{print host, $1, $2}' > "$tmp/known_hosts"
opts=(-p "$ssh_port" -i "$tmp/key" -o IdentitiesOnly=yes -o IdentityAgent=none \
  -o BatchMode=yes -o StrictHostKeyChecking=yes -o UserKnownHostsFile="$tmp/known_hosts")
# -W opens an actual forwarding channel; it fails when PermitOpen denies the destination.
printf 'GET / HTTP/1.0\r\n\r\n' | ssh "${opts[@]}" -W 127.0.0.1:8080 root@127.0.0.1 > "$tmp/forward"
grep -q 'ok' "$tmp/forward"
if ssh "${opts[@]}" -W 127.0.0.1:22 root@127.0.0.1 </dev/null 2>"$tmp/denied"; then
  echo 'Unexpected forwarding access' >&2; exit 1
fi
grep -q 'administratively prohibited' "$tmp/denied"
if ssh "${opts[@]}" root@127.0.0.1 true; then echo 'Unexpected shell access' >&2; exit 1; fi
# Host key survives a restart with the same persistent home.
before=$(docker exec "$name" cat /home/ssh-host-keys/ssh_host_ed25519_key.pub)
docker restart "$name" >/dev/null
[[ "$before" == "$(docker exec "$name" cat /home/ssh-host-keys/ssh_host_ed25519_key.pub)" ]]
# The entrypoint must reject malformed destinations and missing keys.
if docker run --rm -e SSH_PUBLIC_KEY="$(cat "$tmp/key.pub")" -e ALLOWED_DESTINATIONS='*:3306' "$image"; then exit 1; fi
if docker run --rm -e ALLOWED_DESTINATIONS='localhost:3306' "$image"; then exit 1; fi
echo 'Passed: HTTP health, key login, allowed/denied forwarding, shell denial, stable host key, invalid settings.'
