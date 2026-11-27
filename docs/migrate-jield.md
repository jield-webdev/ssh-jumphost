# Migrate the existing Jield jump app away from ACR

These steps update only `jield-db-jump`. They do not change the CMS, database, or plan.
Publish the GHCR image and make its package public first, following the main README.
Keep the old registry until a successful pull, restart, and database connection have been verified.

1. Copy `examples/resource.env.example` to `examples/jield-production.env` and set:

   ```bash
   SUBSCRIPTION='c705fccd-6b23-445c-b929-bf40bf54afda'
   RESOURCE_GROUP='jield-production'
   APP_NAME='jield-db-jump'
   PLAN_ID='/subscriptions/c705fccd-6b23-445c-b929-bf40bf54afda/resourceGroups/jield-production/providers/Microsoft.Web/serverfarms/jield-plan'
   VNET_ID='/subscriptions/c705fccd-6b23-445c-b929-bf40bf54afda/resourceGroups/jield-production/providers/Microsoft.Network/virtualNetworks/jield-production-vnet'
   SUBNET_ID='/subscriptions/c705fccd-6b23-445c-b929-bf40bf54afda/resourceGroups/jield-production/providers/Microsoft.Network/virtualNetworks/jield-production-vnet/subnets/cms-appservice'
   IMAGE='ghcr.io/owner/ssh-jumphost:v1.0.0'
   SSH_PUBLIC_KEY_FILE="$HOME/.ssh/public-key-general-jield-key.pub"
   ALLOWED_DESTINATIONS='jield-poduction.mysql.database.azure.com:3306'
   ```

   Replace `owner` with your GitHub namespace. The `poduction` spelling is the existing
   Azure database name. Check resource IDs against Azure before deploying.

2. Run `./scripts/deploy-azure.sh examples/jield-production.env`. This switches image pulls
   from ACR managed identity to anonymous GHCR. Existing SSH host keys remain on `/home`.
   This deployment interrupts active tunnels.

3. Check HTTP readiness and connect with the two terminals described in the README. Use:

   ```bash
   ssh -N -p 2222 -o IdentitiesOnly=yes -o ExitOnForwardFailure=yes \
     -i ~/.ssh/public-key-general-jield-key.pub \
     -L 127.0.0.1:13306:jield-poduction.mysql.database.azure.com:3306 root@127.0.0.1
   ```

   This public-key path selects the matching identity in the existing 1Password agent.
   On another computer use the matching private key/agent. Verify the host fingerprint:
   `SHA256:t9SGR6h1wzqgxUa+zMQDVzG2zm5G0ReYxR6jZogPMq0` (original deployment).
   Verify a real MySQL connection with TLS hostname/certificate verification, then restart
   the app and repeat to confirm the GHCR image can be pulled and host key stays stable.

4. Once verified, inspect consumers of `jieldjumpc705fccd.azurecr.io` across your subscriptions
   (apps, jobs, clusters, CI and other deployments). The old image is
   `jieldjumpc705fccd.azurecr.io/ssh-jumphost:20261127-key-only`. Only if the registry is
   dedicated to this old jump app and has no remaining consumers, remove it:

   ```bash
   az acr delete --subscription c705fccd-6b23-445c-b929-bf40bf54afda \
     --resource-group jield-production --name jieldjumpc705fccd
   ```

   This is the step that stops the separate ACR charge. The repository extraction alone
   does not stop that charge. Do not delete the shared App Service plan or VNet.

Before deleting ACR, rollback is possible by setting the previous image with
`az webapp config container set --container-image-name ... --container-registry-url https://jieldjumpc705fccd.azurecr.io`
and restoring `acrUseManagedIdentityCreds=true` with `az webapp config set`.
The original app's registry-scoped `AcrPull` assignment/identity is left intact by deployment.
After deleting ACR, roll back using a previous GHCR release instead.
