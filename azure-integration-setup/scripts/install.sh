#!/usr/bin/env bash
# install.sh — az CLI installer for the Nullify Azure Cloud Connector.
#
# This is an alternative to the Terraform module under ../terraform. It
# creates the same resources: an Entra application and service principal,
# a federated identity credential that trusts Nullify's OIDC issuer for your
# Nullify tenant only, and the built-in Reader role at one management group
# or on a list of subscriptions. No client secret is created.
#
# Run it in Azure Cloud Shell (Bash) or anywhere `az login` has signed in to
# the target Entra tenant.
#
# Usage (management-group scope, recommended):
#   export NULLIFY_CUSTOMER_NAME="acme"
#   export NULLIFY_OIDC_ISSUER_URL="https://gcp.nullify.ai"
#   export NULLIFY_TENANT_ID="GitHub-1234567"
#   export NULLIFY_MANAGEMENT_GROUP_ID="acme-root"
#   ./install.sh
#
# Usage (subscription scope):
#   export NULLIFY_SCOPE="subscriptions"
#   export NULLIFY_SUBSCRIPTION_IDS="<subscription guid>,<subscription guid>"
#   ./install.sh
#
# Optional:
#   NULLIFY_APPLICATION_NAME       default nullify-cloud-connector
#   NULLIFY_ENABLE_DIRECTORY_READ  "true" also grants Microsoft Graph
#                                  Directory.Read.All and Policy.Read.All
#                                  (needs a Global Administrator or
#                                  Privileged Role Administrator)
#
# Re-running this script is idempotent: it reuses the application, service
# principal, federated credential and role assignments that already exist.

set -euo pipefail

fail() {
  echo "ERROR: $*" >&2
  exit 1
}

# New Entra objects take a few seconds to replicate; early writes can return 404.
retry() {
  local attempt
  for attempt in 1 2 3 4 5; do
    if "$@"; then
      return 0
    fi
    if [[ "${attempt}" -lt 5 ]]; then
      echo "    waiting for Entra replication (attempt ${attempt}/5)..." >&2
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

ENTRA_TENANT_ID="$(az account show --query tenantId -o tsv)"
[[ -n "${ENTRA_TENANT_ID}" ]] || fail "az is not signed in. Run az login first."

echo "==> Creating Entra application ${DISPLAY_NAME}"
# --display-name matches by prefix, so "acme" would also match "acme-prod". Filter on the exact name.
mapfile -t app_ids < <(az ad app list --filter "displayName eq '${DISPLAY_NAME//\'/\'\'}'" --query "[].appId" -o tsv)
case "${#app_ids[@]}" in
  0) APP_ID="$(az ad app create --display-name "${DISPLAY_NAME}" --sign-in-audience AzureADMyOrg --query appId -o tsv)" ;;
  1) APP_ID="${app_ids[0]}" ;;
  *) fail "more than one Entra application is named ${DISPLAY_NAME}. Delete the extra ones or set NULLIFY_APPLICATION_NAME." ;;
esac

echo "==> Creating service principal"
SP_OBJECT_ID="$(az ad sp list --filter "appId eq '${APP_ID}'" --query "[].id" -o tsv)"
if [[ -z "${SP_OBJECT_ID}" ]]; then
  SP_OBJECT_ID="$(retry az ad sp create --id "${APP_ID}" --query id -o tsv)"
fi

echo "==> Creating federated identity credential ${CREDENTIAL_NAME}"
credential="$(mktemp)"
trap 'rm -f "${credential}"' EXIT
cat >"${credential}" <<EOF
{
  "name": "${CREDENTIAL_NAME}",
  "issuer": "${NULLIFY_OIDC_ISSUER_URL}",
  "subject": "${SUBJECT}",
  "description": "Trusts Nullify's OIDC issuer for federated access scoped to this tenant.",
  "audiences": ["api://AzureADTokenExchange"]
}
EOF
existing_credential="$(retry az ad app federated-credential list --id "${APP_ID}" --query "[?name=='${CREDENTIAL_NAME}'].id" -o tsv)"
if [[ -n "${existing_credential}" ]]; then
  retry az ad app federated-credential update --id "${APP_ID}" --federated-credential-id "${existing_credential}" --parameters "@${credential}" >/dev/null
else
  retry az ad app federated-credential create --id "${APP_ID}" --parameters "@${credential}" >/dev/null
fi

echo "==> Granting the built-in Reader role"
for scope in "${SCOPES[@]}"; do
  assigned="$(az role assignment list --scope "${scope}" --role Reader --query "[?principalId=='${SP_OBJECT_ID}'].id" -o tsv)"
  if [[ -z "${assigned}" ]]; then
    retry az role assignment create \
      --assignee-object-id "${SP_OBJECT_ID}" \
      --assignee-principal-type ServicePrincipal \
      --role Reader \
      --scope "${scope}" >/dev/null
  fi
  echo "    Reader on ${scope}"
done

if [[ "${ENABLE_DIRECTORY_READ}" == "true" ]]; then
  echo "==> Granting Microsoft Graph Directory.Read.All and Policy.Read.All"
  MSGRAPH_SP_ID="$(az ad sp show --id "${MSGRAPH_APP_ID}" --query id -o tsv)"
  for permission in Directory.Read.All Policy.Read.All; do
    role_id="$(az ad sp show --id "${MSGRAPH_APP_ID}" --query "appRoles[?value=='${permission}'].id" -o tsv)"
    [[ -n "${role_id}" ]] || fail "Microsoft Graph has no application role ${permission}."
    granted="$(az rest --method GET --uri "${GRAPH}/servicePrincipals/${SP_OBJECT_ID}/appRoleAssignments" --query "value[?appRoleId=='${role_id}'].id" -o tsv)"
    if [[ -z "${granted}" ]]; then
      retry az rest --method POST \
        --uri "${GRAPH}/servicePrincipals/${SP_OBJECT_ID}/appRoleAssignments" \
        --headers "Content-Type=application/json" \
        --body "{\"principalId\":\"${SP_OBJECT_ID}\",\"resourceId\":\"${MSGRAPH_SP_ID}\",\"appRoleId\":\"${role_id}\"}" >/dev/null
    fi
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
echo "To revoke access, run uninstall.sh with the same NULLIFY_ settings you used here."
