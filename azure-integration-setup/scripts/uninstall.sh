#!/usr/bin/env bash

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

ENTRA_TENANT_ID="$(az account show --query tenantId -o tsv)" || fail "az is not signed in. Run az login first."
[[ -n "${ENTRA_TENANT_ID}" ]] || fail "az is not signed in. Run az login first."

escaped_display_name=${DISPLAY_NAME//\'/\'\'}
app_ids="$(az ad app list --filter "displayName eq '${escaped_display_name}'" --query "[].appId" -o tsv)"
if [[ -z "${app_ids}" ]]; then
  echo "No Entra application is named ${DISPLAY_NAME}. Nothing to remove."
  exit 0
fi
if [[ "${app_ids}" == *$'\n'* ]]; then
  fail "more than one Entra application is named ${DISPLAY_NAME}. Remove them in the Entra portal."
fi
APP_ID="${app_ids}"

credential_id="$(az ad app federated-credential list --id "${APP_ID}" --query "[?name=='nullify-oidc'].id" -o tsv)"
[[ -n "${credential_id}" ]] || fail "${APP_ID} has no nullify-oidc credential. Refusing to delete it."
[[ "${NULLIFY_CONFIRM_UNINSTALL:-}" == "${APP_ID}" ]] || fail "Review application ${APP_ID} in tenant ${ENTRA_TENANT_ID}, then set NULLIFY_CONFIRM_UNINSTALL=${APP_ID} to delete it. For Terraform-managed applications, use terraform destroy."

SP_OBJECT_ID="$(az ad sp list --filter "appId eq '${APP_ID}'" --query "[].id" -o tsv)"
source "$(dirname "$0")/app-settings.sh"
definitions=()
assignments=""
if [[ -n "${SP_OBJECT_ID}" ]]; then
  [[ "${SP_OBJECT_ID}" != *$'\n'* ]] || fail "expected one service principal for ${APP_ID}."
  for scope in "${SCOPES[@]}"; do
    scoped_assignments="$(az role assignment list --scope "${scope}" --role Reader --query "[?principalId=='${SP_OBJECT_ID}'].id" -o tsv)"
    assignments+="${scoped_assignments}"$'\n'
    settings_name="$(settings_role "$APP_ID" "$scope" uninstall)"
    if [[ -n "$settings_name" ]]; then
      definitions+=("$scope" "$settings_name")
      scoped_assignments="$(az role assignment list --scope "$scope" --role "$settings_name" --query "[?principalId=='${SP_OBJECT_ID}'].id" -o tsv)"
      assignments+="$scoped_assignments"$'\n'
    fi
  done

  echo "==> Removing connector role assignments at the supplied scopes"
  while IFS= read -r assignment; do
    [[ -n "${assignment}" ]] || continue
    az role assignment delete --ids "${assignment}" >/dev/null
    echo "    ${assignment}"
  done <<<"${assignments}"
  for ((i=0; i<${#definitions[@]}; i+=2)); do
    az role definition delete --scope "${definitions[i]}" --name "${definitions[i+1]}"
  done
fi

echo "==> Deleting Entra application ${DISPLAY_NAME}"
az ad app delete --id "${APP_ID}"

echo
echo "Nullify Azure integration uninstalled at the supplied scopes."
echo "Reader assignments at any other scopes were not searched or removed. Remove those assignments separately."
