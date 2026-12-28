#!/usr/bin/env bash

set -euo pipefail

fail() {
  echo "ERROR: $*" >&2
  exit 1
}

retry() {
  local attempt
  for attempt in 1 2 3 4 5; do
    if "$@"; then
      return 0
    fi
    if [[ "${attempt}" -lt 5 ]]; then
      echo "    retrying Azure operation (attempt ${attempt}/5)..." >&2
      sleep 10
    fi
  done
  return 1
}

: "${NULLIFY_CUSTOMER_NAME:?NULLIFY_CUSTOMER_NAME is required (2-30 characters)}"
: "${NULLIFY_OIDC_ISSUER_URL:?NULLIFY_OIDC_ISSUER_URL is required (e.g. https://gcp.nullify.ai)}"
: "${NULLIFY_TENANT_ID:?NULLIFY_TENANT_ID is required (copy the raw value from the Nullify console)}"

SCOPE="${NULLIFY_SCOPE:-management_group}"
APPLICATION_NAME="${NULLIFY_APPLICATION_NAME:-nullify-cloud-connector}"
ENABLE_DIRECTORY_READ="${NULLIFY_ENABLE_DIRECTORY_READ:-false}"
DISPLAY_NAME="${APPLICATION_NAME}-${NULLIFY_CUSTOMER_NAME}"
SUBJECT="nullify-tenant:${NULLIFY_TENANT_ID}"
CREDENTIAL_NAME="nullify-oidc"
MSGRAPH_APP_ID="00000003-0000-0000-c000-000000000000"
GRAPH="https://graph.microsoft.com/v1.0"

if [[ "${#NULLIFY_CUSTOMER_NAME}" -lt 2 || "${#NULLIFY_CUSTOMER_NAME}" -gt 30 ]]; then
  fail "NULLIFY_CUSTOMER_NAME must be between 2 and 30 characters."
fi
if [[ "${NULLIFY_OIDC_ISSUER_URL}" != https://* || "${NULLIFY_OIDC_ISSUER_URL}" == */ ]]; then
  fail "NULLIFY_OIDC_ISSUER_URL must start with https:// and not end with a trailing slash."
fi
if [[ ! "${NULLIFY_TENANT_ID}" =~ ^[A-Za-z0-9_-]{1,100}$ ]]; then
  fail "NULLIFY_TENANT_ID must be 1-100 characters of [A-Za-z0-9_-]. Paste the raw tenant id; do not include the nullify-tenant: prefix."
fi
if [[ "${ENABLE_DIRECTORY_READ}" != "true" && "${ENABLE_DIRECTORY_READ}" != "false" ]]; then
  fail "NULLIFY_ENABLE_DIRECTORY_READ must be \"true\" or \"false\"."
fi

ENABLE_APP_SETTINGS_READ="${NULLIFY_ENABLE_APP_SETTINGS_READ-false}"
case "$ENABLE_APP_SETTINGS_READ" in
  true) source "$(dirname "$0")/app-settings.sh" ;;
  false) ;;
  *) fail "NULLIFY_ENABLE_APP_SETTINGS_READ must be true or false." ;;
esac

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

command -v jq >/dev/null || fail "jq is required. Use Azure Cloud Shell or install jq."

ENTRA_TENANT_ID="$(az account show --query tenantId -o tsv)" || fail "az is not signed in. Run az login first."
[[ -n "${ENTRA_TENANT_ID}" ]] || fail "az is not signed in. Run az login first."

echo "==> Creating Entra application ${DISPLAY_NAME}"
escaped_display_name=${DISPLAY_NAME//\'/\'\'}
app_ids="$(az ad app list --filter "displayName eq '${escaped_display_name}'" --query "[].appId" -o tsv)"
if [[ -z "${app_ids}" ]]; then
  APP_ID="$(az ad app create --display-name "${DISPLAY_NAME}" --sign-in-audience AzureADMyOrg --query appId -o tsv)"
elif [[ "${app_ids}" == *$'\n'* ]]; then
  fail "more than one Entra application is named ${DISPLAY_NAME}. Delete the extra ones or set NULLIFY_APPLICATION_NAME."
else
  APP_ID="${app_ids}"
fi

ensure_service_principal() {
  local principal
  principal="$(az ad sp list --filter "appId eq '${APP_ID}'" --query "[].id" -o tsv)" || return
  if [[ -n "${principal}" ]]; then
    printf '%s\n' "${principal}"
  else
    az ad sp create --id "${APP_ID}" --query id -o tsv
  fi
}

echo "==> Creating service principal"
SP_OBJECT_ID="$(retry ensure_service_principal)"
[[ -n "${SP_OBJECT_ID}" && "${SP_OBJECT_ID}" != *$'\n'* ]] || fail "expected one service principal for ${APP_ID}."

echo "==> Creating federated identity credential ${CREDENTIAL_NAME}"
credential="$(mktemp)"
trap 'rm -f "${credential}"' EXIT
jq -n --arg name "${CREDENTIAL_NAME}" --arg issuer "${NULLIFY_OIDC_ISSUER_URL}" --arg subject "${SUBJECT}" \
  '{name: $name, issuer: $issuer, subject: $subject,
    description: "Trusts Nullify OIDC for federated access scoped to this tenant.",
    audiences: ["api://AzureADTokenExchange"]}' >"${credential}"

ensure_credential() {
  local existing
  existing="$(az ad app federated-credential list --id "${APP_ID}" --query "[?name=='${CREDENTIAL_NAME}'].id" -o tsv)" || return
  if [[ -n "${existing}" ]]; then
    az ad app federated-credential update --id "${APP_ID}" --federated-credential-id "${existing}" --parameters "@${credential}"
  else
    az ad app federated-credential create --id "${APP_ID}" --parameters "@${credential}"
  fi
}

retry ensure_credential >/dev/null

ensure_assignment() {
  local role=$1 assigned
  assigned="$(az role assignment list --scope "${scope}" --role "$role" --query "[?principalId=='${SP_OBJECT_ID}'].id" -o tsv)" || return
  if [[ -z "${assigned}" ]]; then
    az role assignment create \
      --assignee-object-id "${SP_OBJECT_ID}" \
      --assignee-principal-type ServicePrincipal \
      --role "$role" \
      --scope "${scope}"
  fi
}

echo "==> Granting the built-in Reader role"
for scope in "${SCOPES[@]}"; do
  retry ensure_assignment Reader >/dev/null
  echo "    Reader on ${scope}"
  if [[ "$ENABLE_APP_SETTINGS_READ" == true ]]; then
    settings_name="$(retry settings_role "$APP_ID" "$scope" install)"
    retry ensure_assignment "$settings_name" >/dev/null
    echo "    App settings and publishing credentials on $scope"
  fi
done

ensure_graph_grant() {
  local granted
  granted="$(az rest --method GET --uri "${GRAPH}/servicePrincipals/${SP_OBJECT_ID}/appRoleAssignments" --query "value[?appRoleId=='${role_id}'].id" -o tsv)" || return
  if [[ -z "${granted}" ]]; then
    az rest --method POST \
      --uri "${GRAPH}/servicePrincipals/${SP_OBJECT_ID}/appRoleAssignments" \
      --headers "Content-Type=application/json" \
      --body "{\"principalId\":\"${SP_OBJECT_ID}\",\"resourceId\":\"${MSGRAPH_SP_ID}\",\"appRoleId\":\"${role_id}\"}"
  fi
}

if [[ "${ENABLE_DIRECTORY_READ}" == "true" ]]; then
  echo "==> Granting Microsoft Graph Directory.Read.All and Policy.Read.All"
  MSGRAPH_SP_ID="$(az ad sp show --id "${MSGRAPH_APP_ID}" --query id -o tsv)"
  for permission in Directory.Read.All Policy.Read.All; do
    role_id="$(az ad sp show --id "${MSGRAPH_APP_ID}" --query "appRoles[?value=='${permission}'].id" -o tsv)"
    [[ -n "${role_id}" ]] || fail "Microsoft Graph has no application role ${permission}."
    retry ensure_graph_grant >/dev/null
    echo "    ${permission}"
  done
fi

echo
echo "Nullify Azure integration installed successfully."
echo "Federated credential subject: ${SUBJECT}"
echo
echo "Paste these values into the Nullify console under Settings -> Connectors -> Azure:"
echo "  Tenant ID:  ${ENTRA_TENANT_ID}"
echo "  Client ID:  ${APP_ID}"
echo
echo "Set the auth mode to Workload Identity Federation. In Subscriptions, add and enable at least one subscription covered by this grant, including for management-group scope. Select Save changes, then Validate."
echo "This installer only adds grants. To reduce access, remove the old grants explicitly or uninstall with every old scope before reinstalling."
echo "To revoke access, run uninstall.sh with the same scope settings and NULLIFY_CONFIRM_UNINSTALL=${APP_ID}."
