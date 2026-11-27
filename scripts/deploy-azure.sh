#!/usr/bin/env bash
# Deploys a dedicated, classic single-container Linux App Service. Does not delete resources.
set -euo pipefail
if [[ $# != 1 ]]; then echo "Usage: $0 examples/my-resource.env" >&2; exit 1; fi
source "$1"
: "${SUBSCRIPTION:?}" "${RESOURCE_GROUP:?}" "${APP_NAME:?}" "${PLAN_ID:?}"
: "${VNET_ID:?}" "${SUBNET_ID:?}" "${IMAGE:?}" "${SSH_PUBLIC_KEY_FILE:?}" "${ALLOWED_DESTINATIONS:?}"
[[ "$IMAGE" == ghcr.io/* ]] || { echo 'Use a public ghcr.io image' >&2; exit 1; }
ssh-keygen -lf "$SSH_PUBLIC_KEY_FILE" >/dev/null
SSH_PUBLIC_KEY=$(cat "$SSH_PUBLIC_KEY_FILE")
# Prevent an unnoticed subscription mismatch in resource IDs.
for id in "$PLAN_ID" "$VNET_ID" "$SUBNET_ID"; do
  [[ "$id" == /subscriptions/"$SUBSCRIPTION"/* ]] || { echo "Subscription mismatch: $id" >&2; exit 1; }
done
args=(--subscription "$SUBSCRIPTION" --resource-group "$RESOURCE_GROUP" --name "$APP_NAME")
# Fail on auth/network errors rather than misinterpreting them as a missing app.
exists=$(az webapp list --subscription "$SUBSCRIPTION" --resource-group "$RESOURCE_GROUP" --query "[?name=='$APP_NAME'].name | [0]" -o tsv)
if [[ -z "$exists" ]]; then
  az webapp create "${args[@]}" --plan "$PLAN_ID" --container-image-name "$IMAGE" --sitecontainers-app false --output none
fi
az webapp config appsettings set "${args[@]}" --settings \
  WEBSITES_PORT=8080 WEBSITES_ENABLE_APP_SERVICE_STORAGE=true \
  SSH_PUBLIC_KEY="$SSH_PUBLIC_KEY" ALLOWED_DESTINATIONS="$ALLOWED_DESTINATIONS" --output none
# Remove legacy ACR auth when migrating. Leave the managed identity itself intact.
az webapp config set "${args[@]}" --generic-configurations '{"acrUseManagedIdentityCreds":false}' --output none
az webapp config appsettings delete "${args[@]}" --setting-names DOCKER_REGISTRY_SERVER_USERNAME DOCKER_REGISTRY_SERVER_PASSWORD --output none
az webapp config container set "${args[@]}" --container-image-name "$IMAGE" --container-registry-url https://ghcr.io --output none
az webapp update "${args[@]}" --https-only true --output none
az webapp vnet-integration add "${args[@]}" --vnet "$VNET_ID" --subnet "$SUBNET_ID" --output none
az webapp restart "${args[@]}" --output none
printf 'Deployed %s. Verify health and SSH before removing any old registry.\n' "$APP_NAME"
