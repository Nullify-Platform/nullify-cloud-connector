#!/usr/bin/env bash
# uninstall.sh — revoke the Nullify Azure Cloud Connector installed by install.sh.
#
# This is the az CLI counterpart to `terraform destroy`. If you used the
# Terraform module, run `terraform destroy` instead.
#
# Usage: set the same scope variables you gave install.sh.
#   export NULLIFY_CUSTOMER_NAME="acme"
#   export NULLIFY_MANAGEMENT_GROUP_ID="acme-root"
#   # or: export NULLIFY_SCOPE=subscriptions NULLIFY_SUBSCRIPTION_IDS="<guid>,<guid>"
#   ./uninstall.sh
#
# It removes the connector's Reader role assignment at each scope, then
# deletes the Entra application. Deleting the application also deletes its
# service principal, federated credential and Microsoft Graph permission
# grants. Running it again when nothing is left succeeds.

set -euo pipefail

fail() {
  echo "ERROR: $*" >&2
  exit 1
}

: "${NULLIFY_CUSTOMER_NAME:?NULLIFY_CUSTOMER_NAME is required}"

SCOPE="${NULLIFY_SCOPE:-management_group}"
APPLICATION_NAME="${NULLIFY_APPLICATION_NAME:-nullify-cloud-connector}"
DISPLAY_NAME="${APPLICATION_NAME}-${NULLIFY_CUSTOMER_NAME}"

SCOPES=()
case "${SCOPE}" in
  management_group)
    [[ -n "${NULLIFY_MANAGEMENT_GROUP_ID:-}" ]] || fail "NULLIFY_SCOPE=management_group requires NULLIFY_MANAGEMENT_GROUP_ID."
    SCOPES+=("/providers/Microsoft.Management/managementGroups/${NULLIFY_MANAGEMENT_GROUP_ID}")
    ;;
  subscriptions)
    IFS=', ' read -r -a subscription_ids <<<"${NULLIFY_SUBSCRIPTION_IDS:-}"
    for subscription_id in "${subscription_ids[@]}"; do
      [[ -n "${subscription_id}" ]] || continue
      [[ "${subscription_id}" =~ ^[0-9a-fA-F-]{36}$ ]] || fail "each NULLIFY_SUBSCRIPTION_IDS entry must be a 36-character subscription GUID: ${subscription_id}"
      SCOPES+=("/subscriptions/${subscription_id}")
    done
    [[ "${#SCOPES[@]}" -gt 0 ]] || fail "NULLIFY_SCOPE=subscriptions requires NULLIFY_SUBSCRIPTION_IDS."
    ;;
  *)
    fail "NULLIFY_SCOPE must be \"management_group\" or \"subscriptions\"."
    ;;
esac

# --display-name matches by prefix, so "acme" would also match "acme-prod". Filter on the exact name.
mapfile -t app_ids < <(az ad app list --filter "displayName eq '${DISPLAY_NAME//\'/\'\'}'" --query "[].appId" -o tsv)
if [[ "${#app_ids[@]}" -eq 0 ]]; then
  echo "No Entra application is named ${DISPLAY_NAME}. Nothing to remove."
  exit 0
fi
if [[ "${#app_ids[@]}" -gt 1 ]]; then
  fail "more than one Entra application is named ${DISPLAY_NAME}. Remove them in the Entra portal."
fi
APP_ID="${app_ids[0]}"

SP_OBJECT_ID="$(az ad sp list --filter "appId eq '${APP_ID}'" --query "[].id" -o tsv)"
if [[ -n "${SP_OBJECT_ID}" ]]; then
  echo "==> Removing Reader role assignments"
  for scope in "${SCOPES[@]}"; do
    mapfile -t assignments < <(az role assignment list --scope "${scope}" --role Reader --query "[?principalId=='${SP_OBJECT_ID}'].id" -o tsv)
    for assignment in "${assignments[@]}"; do
      az role assignment delete --ids "${assignment}" >/dev/null
      echo "    ${assignment}"
    done
  done
fi

echo "==> Deleting Entra application ${DISPLAY_NAME}"
az ad app delete --id "${APP_ID}"

echo
echo "Nullify Azure integration uninstalled."
