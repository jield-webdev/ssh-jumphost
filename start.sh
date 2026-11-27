#!/bin/sh
set -eu

: "${SSH_PUBLIC_KEY:?Set SSH_PUBLIC_KEY to one or more SSH public keys}"
# DATABASE_HOST remains compatible with the original MySQL-only deployment.
if [ -z "${ALLOWED_DESTINATIONS:-}" ]; then
  : "${DATABASE_HOST:?Set ALLOWED_DESTINATIONS (host:port pairs separated by spaces)}"
  ALLOWED_DESTINATIONS="$DATABASE_HOST:${DATABASE_PORT:-3306}"
fi
set -f
for destination in $ALLOWED_DESTINATIONS; do
  host=${destination%:*}
  port=${destination##*:}
  case "$host" in
    ''|*[!a-zA-Z0-9.-]*) echo "Invalid destination host: $host" >&2; exit 1 ;;
  esac
  case "$port" in
    ''|*[!0-9]*|??????*) echo "Invalid destination port: $port" >&2; exit 1 ;;
  esac
  if [ "$port" -lt 1 ] || [ "$port" -gt 65535 ] || [ "$host:$port" != "$destination" ]; then
    echo "Invalid destination: $destination" >&2; exit 1
  fi
done
umask 077
mkdir -p /root/.ssh /home/ssh-host-keys
printf '%s\n' "$SSH_PUBLIC_KEY" > /root/.ssh/authorized_keys
ssh-keygen -lf /root/.ssh/authorized_keys >/dev/null
if [ ! -f /home/ssh-host-keys/ssh_host_ed25519_key ]; then
  ssh-keygen -q -t ed25519 -N '' -f /home/ssh-host-keys/ssh_host_ed25519_key
fi
/usr/sbin/sshd -t -o "PermitOpen=$ALLOWED_DESTINATIONS"
busybox-extras httpd -p 8080 -h /srv/health
exec /usr/sbin/sshd -D -e -o "PermitOpen=$ALLOWED_DESTINATIONS"
