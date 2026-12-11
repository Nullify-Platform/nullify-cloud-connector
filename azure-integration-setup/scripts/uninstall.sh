#!/usr/bin/env bash
# uninstall.sh — revoke the Nullify Azure Cloud Connector installed by install.sh.
#
# This is the az CLI counterpart to `terraform destroy`. If you used the
# Terraform module, run `terraform destroy` instead.
#
# Usage:
#   export NULLIFY_CUSTOMER_NAME="acme"
#   ./uninstall.sh
#
# It removes every Reader role assignment held by the connector's service
# principal, then deletes the Entra application. Deleting the application
# also deletes its service principal, federated credential and Microsoft
# Graph permission grants. Running it again when nothing is left succeeds.

set -euo pipefail

: "${NULLIFY_CUSTOMER_NAME:?NULLIFY_CUSTOMER_NAME is required}"

APPLICATION_NAME="${NULLIFY_APPLICATION_NAME:-nullify-cloud-connector}"
DISPLAY_NAME="${APPLICATION_NAME}-${NULLIFY_CUSTOMER_NAME}"

mapfile -t app_ids < <(az ad app list --display-name "${DISPLAY_NAME}" --query "[].appId" -o tsv)
if [[ "${#app_ids[@]}" -eq 0 ]]; then
  echo "No Entra application is named ${DISPLAY_NAME}. Nothing to remove."
  exit 0
fi
if [[ "${#app_ids[@]}" -gt 1 ]]; then
  echo "ERROR: more than one Entra application is named ${DISPLAY_NAME}. Remove them in the Entra portal." >&2
  exit 1
fi
APP_ID="${app_ids[0]}"

SP_OBJECT_ID="$(az ad sp list --filter "appId eq '${APP_ID}'" --query "[].id" -o tsv)"
if [[ -n "${SP_OBJECT_ID}" ]]; then
  echo "==> Removing Reader role assignments"
  mapfile -t assignments < <(az role assignment list --assignee "${SP_OBJECT_ID}" --all --query "[?roleDefinitionName=='Reader'].id" -o tsv)
  for assignment in "${assignments[@]}"; do
    az role assignment delete --ids "${assignment}" >/dev/null
    echo "    ${assignment}"
  done
fi

echo "==> Deleting Entra application ${DISPLAY_NAME}"
az ad app delete --id "${APP_ID}"

echo
echo "Nullify Azure integration uninstalled."
