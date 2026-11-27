# SSH jump host

A small Alpine/OpenSSH container for reaching private services through Azure App Service.
Deploy a dedicated jump app next to each private network; reuse the same image everywhere.
MySQL, PostgreSQL, Redis, and other TCP services are supported through an explicit destination allowlist.

Images are built by GitHub Actions and stored on **GitHub Container Registry (GHCR)**.
You do not need an Azure Container Registry, registry managed identity, or registry password
when the GHCR package is public. App Service hosting and networking still have their normal costs.
No keys, database passwords, or deployment-specific settings are baked into the image.

## 1. Publish the image once

Requirements: Git, GitHub CLI (`gh`), a GitHub account with Actions/Packages enabled.
From this directory, create a repository (choose your account or organization):

```bash
gh auth login
gh repo create OWNER/ssh-jumphost --private --source=. --remote=origin --push
git tag v1.0.0
git push origin v1.0.0
```

The `Container` workflow tests and publishes `ghcr.io/owner/ssh-jumphost:v1.0.0` and
`sha-<full-commit-sha>` on pushes to main and version tags. PRs build and test without publishing.
Image names must be lowercase. Use a new version for every release; do not move existing version tags.
For stronger pinning use the digest printed by the build: `ghcr.io/owner/ssh-jumphost@sha256:...`.

**After the first successful publish**, open your GitHub profile/organization → Packages →
ssh-jumphost → Package settings → Change visibility → **Public**. Package visibility is
separate from repository visibility: the repository can remain private. First publication
is private by default. Only generic image contents become public.
Test anonymous access (with Docker installed):

```bash
mkdir -p /tmp/jumphost-anonymous-docker
DOCKER_CONFIG=/tmp/jumphost-anonymous-docker docker pull ghcr.io/owner/ssh-jumphost:v1.0.0
```

If organization policy prevents public packages, use a namespace that permits them or
configure private GHCR pull credentials separately; the deployment script assumes public access.

## 2. Deploy for each resource/network

Requirements: Azure CLI, `az login`, an existing resource group, a **Linux App Service plan**
with VNet integration support, and a subnet delegated to `Microsoft.Web/serverFarms`.
The plan and VNet must be in the same Azure region. Use a separate dedicated jump app:
this script configures the image/settings on the named app, so never name your CMS app.
The script targets classic single-container App Service, not sidecar-enabled apps.

```bash
cp examples/resource.env.example examples/production.env
# Edit the copy: subscription, resource IDs, app name, image, public key path, destinations.
./scripts/deploy-azure.sh examples/production.env
curl --fail https://YOUR-APP.azurewebsites.net/
```

Use one env file per jump app and repeat the last command for each. Copies are ignored by Git.
The script creates the app if missing, reuses your plan, configures persistent host keys,
sets public GHCR pulls, and attaches VNet integration. Re-running updates that jump app and
interrupts active tunnels. It does not create/delete networks, plans, databases, or registries.
It requires permission to configure apps and join the integration subnet.

VNet integration provides the route, but your network must also permit access: link private DNS
zones to the VNet, allow destination ports through NSGs/firewalls, and ensure private endpoints
or private database access are reachable. Use the **exact same hostname and port** in your SSH
forward and `ALLOWED_DESTINATIONS`. Wildcards and IPv6 literals are not supported.
One app can allow multiple destinations in the same reachable network. Deploy separate apps
and SSH keys when resources need separate access boundaries; every configured key can reach
every allowed destination on that app.

## 3. Connect

Terminal 1, keep running (requires Azure SCM tunnel permissions and network access to SCM):

```bash
az webapp create-remote-connection --subscription YOUR-SUBSCRIPTION \
  --resource-group YOUR-GROUP --name YOUR-APP --port 2222
```

Ignore the legacy password printed by Azure CLI; this container accepts public keys only.
Terminal 2, keep running:

```bash
ssh -N -p 2222 -i ~/.ssh/id_ed25519 \
  -o IdentitiesOnly=yes -o ExitOnForwardFailure=yes \
  -L 127.0.0.1:13306:mysql.example.internal:3306 root@127.0.0.1
```

Use the matching private key or an identity provided by your SSH agent/1Password.
If the local port is occupied, choose another Azure tunnel port and match `ssh -p`.
Each jump app has its own host key. To avoid localhost key collisions, add
`-o HostKeyAlias=YOUR-APP` and verify its fingerprint through Azure:

```bash
az webapp exec --subscription YOUR-SUBSCRIPTION --resource-group YOUR-GROUP \
  --name YOUR-APP --shell /bin/sh
# Inside the container:
ssh-keygen -lf /home/ssh-host-keys/ssh_host_ed25519_key.pub
```

Connect the database client to `127.0.0.1:13306`. Keep database TLS and certificate/hostname
verification enabled. The TLS server name must be the original database hostname; configure
a separate TLS server name or use the client's built-in SSH tunneling with the real database
hostname. Your database credentials belong in the database client, not this app.
SSH passwords, interactive shells, agent forwarding, and remote forwarding are disabled.
Portal password-based WebSSH is not supported; use `az webapp exec` for administration.

## Configuration

| Setting                                    | Purpose                                                         |
|--------------------------------------------|-----------------------------------------------------------------|
| `SSH_PUBLIC_KEY`                           | Required public key(s), newline separated. Never a private key. |
| `ALLOWED_DESTINATIONS`                     | Space-separated `hostname:port` pairs; no wildcards.            |
| `DATABASE_HOST` / `DATABASE_PORT`          | Legacy fallback if allowlist is absent; port defaults to 3306.  |
| `WEBSITES_PORT=8080`                       | App Service HTTP health port; returns `ok`.                     |
| `WEBSITES_ENABLE_APP_SERVICE_STORAGE=true` | Persists host key in `/home/ssh-host-keys`.                     |

The public HTTP endpoint exposes only readiness. SSH listens internally on 2222 and is
reached via Azure's authenticated SCM tunnel, not through the public HTTP port.
The HTTP response confirms startup, not database reachability. Verify an actual connection.
Rotate keys/destinations by updating your env file/public key file and re-running deployment.
Rollback by selecting the previous image tag/digest in the env file and re-running.

## Local build and test

Docker and OpenSSH client tools are required:

```bash
docker build --platform linux/amd64 -t ssh-jumphost:test .
./scripts/smoke-test.sh ssh-jumphost:test
```

The smoke test creates only temporary local containers and keys. It checks key authentication,
HTTP health, permitted and forbidden forwarding, denied shells, stable host keys on restart,
and rejection of invalid configuration. It does not require Azure or database credentials.
For a local deployment persist `/home` in a named Docker volume and bind port 2222 to loopback;
a container needs network/DNS access to its permitted destinations.

References: [GHCR authentication and visibility](https://docs.github.com/en/packages/working-with-a-github-packages-registry/working-with-the-container-registry),
[App Service custom containers](https://learn.microsoft.com/en-us/azure/app-service/configure-custom-container).
