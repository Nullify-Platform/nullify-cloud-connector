# Nullify Azure Cloud Connector — Terraform

Provisions access to your Azure environment for the Nullify Cloud Connector,
using Workload Identity Federation (WIF). Access is read-only by default. The
[app settings option](#optional-app-settings-access) also exposes publishing
credentials.

## What this provisions

- An **Entra application registration** + **service principal** Nullify
  authenticates as.
- A **federated identity credential** on that application, pinned to Nullify's
  OIDC issuer and to your specific Nullify tenant id (via the credential
  subject `nullify-tenant:<tenant_id>`).
- A single **built-in Reader** role assignment, at either a management group
  (recommended — inherited by every subscription underneath) or on a list of
  specific subscriptions.

## Optional ACR image inventory access

Terraform leaves registry data access disabled by default. Set
`enable_acr_image_inventory = true` in your Terraform variables to grant
`AcrPull` to the connector service principal at each Reader scope. This lets
the connector list repositories and manifests **and pull image contents**.
The grant covers all registries in the selected subscriptions, including
future registries. A management group grant also applies to all descendant
subscriptions. Choose individual subscriptions to limit access.

Registries using [ABAC repository permissions](https://learn.microsoft.com/en-us/azure/container-registry/container-registry-rbac-built-in-roles-overview)
do not honor `AcrPull`. This option adds no ABAC roles. To remove the
Terraform-managed grants, set the option to `false` and apply again.
This Terraform-only option leaves Reader, app settings and Microsoft Graph
permissions unchanged.

## Optional app settings access

Leave this off unless you want the connector to read sensitive configuration
for App Service and Function Apps and their deployment slots. This includes
app settings, connection strings and **publishing credentials**. The grant
covers every site at each Reader scope, including inherited subscriptions
under a management group. Use individual subscriptions to limit access.

Set `enable_app_settings_read = true` in Terraform or export
`NULLIFY_ENABLE_APP_SETTINGS_READ=true` before running the CLI installer.
Both default to false. Each scope gets one custom role assigned to the
connector service principal with only these actions:

- `Microsoft.Web/sites/config/list/action`
- `Microsoft.Web/sites/slots/config/list/action`

Azure uses the same actions for app settings and publishing credentials, so
the role cannot exclude the credentials. Anyone who holds them can deploy code
to an app that has SCM or FTP basic authentication enabled. Before you enable
this option, [disable SCM and FTP basic authentication](https://learn.microsoft.com/en-us/azure/app-service/configure-basic-auth-disable)
on every app and slot in scope.

The installer needs permission to create and delete role definitions as well
as role assignments at each scope. No extra directory consent is required.
Keep `app-settings.sh` beside the CLI scripts. The installer checks the
role description, scope and permissions before reuse or removal. If a role
has changed, review it manually before retrying. Do not share these roles
with other principals. Azure can reject deletion while assignments remain.

To revoke the grant in Terraform, set the option to false and apply.
For the CLI, remove the connector's **Nullify App Settings** assignments
and unused definitions at every original scope, or uninstall and reinstall
without the option. Disabling the option on a CLI rerun leaves existing
access in place.

## Optional: Entra directory read

The built-in Reader role covers every ARM-plane resource, **including RBAC role
assignments**. It grants nothing on the Microsoft Graph plane, so Nullify's
Entra directory processors (service principals, applications, users, groups,
credential expiry) and its conditional-access-policy processor read nothing and
degrade to a no-op.

Set `enable_directory_read = true` to additionally grant the connector two
admin-consented Microsoft Graph application permissions:

| Permission           | Enables                                                                  |
| -------------------- | ------------------------------------------------------------------------ |
| `Directory.Read.All` | Entra service principals, applications, users, groups, credential-expiry |
| `Policy.Read.All`    | Conditional access policies                                              |

This is **opt-in and default-off**. `Directory.Read.All` is a tenant-wide
directory read — a materially larger grant than ARM Reader — and consenting to
it requires a **Global Administrator** (or Privileged Role Administrator). If
you only want cloud-resource and RBAC coverage, leave it off.

## Authentication mode

This module provisions **workload identity federation (WIF)** — the app carries
a federated credential trusting Nullify's OIDC issuer, and **no client secret or
certificate is created**. WIF is the recommended mode: there is no long-lived
credential to store, rotate, or leak, and access is revoked by deleting the
federated credential.

Nullify also supports a **service principal** auth mode (a client secret on the
same app). This module deliberately does **not** provision that secret: a
Terraform-managed secret would live in Terraform state and `terraform output`,
reintroducing exactly the secret-handling burden WIF removes. If your
environment cannot use federation, create a client secret on the application
yourself (Entra portal → the app → Certificates & secrets, or
`az ad app credential reset`), then select **Service Principal** mode in the
Nullify console and paste the secret there. The app, service principal, and
Reader role this module creates are used unchanged for both modes — only the
credential type on the app differs.

## Prerequisites

### Installer-side permissions

The operator running `terraform apply` needs, in the target Entra tenant:

- **Application Administrator** (or equivalent) to create the app registration,
  service principal, and federated credential.
- **User Access Administrator** or **Owner** on the target management group or
  subscriptions to create the Reader role assignment.

Authenticate with `az login` before running Terraform; both providers pick up
the az CLI session.

## Quick start

```sh
cd terraform
cp terraform.tfvars.example terraform.tfvars
# edit terraform.tfvars
terraform init
terraform plan
terraform apply
```

Paste the `entra_tenant_id` and `application_client_id` outputs into the Nullify
console under **Settings → Connectors → Azure**, set the auth mode to
**Workload Identity Federation**, and add and enable at least one subscription
covered by the Terraform grant. This subscription step also applies to
management-group grants. Select **Save changes**, then **Validate**.

## Without Terraform: az CLI installer

`../scripts/install.sh` provisions the application, service principal, federated
credential and Reader grants with the az CLI. It requires Bash (3.2 or later),
`az` and `jq`, all available in Azure Cloud Shell. After `az login`, use the
same installer-side permissions:

```sh
cd azure-integration-setup/scripts
export NULLIFY_CUSTOMER_NAME="acme"
export NULLIFY_OIDC_ISSUER_URL="<issuer from the Nullify console>"
export NULLIFY_TENANT_ID="<raw tenant id from the Nullify console>"
export NULLIFY_MANAGEMENT_GROUP_ID="<management group id>"
# or: export NULLIFY_SCOPE=subscriptions NULLIFY_SUBSCRIPTION_IDS="<guid>,<guid>"
# optional: export NULLIFY_ENABLE_DIRECTORY_READ=true
./install.sh
```

It prints the Tenant ID and Client ID to paste into the console.
`NULLIFY_APPLICATION_NAME` defaults to `nullify-cloud-connector`; the application
display name is `<application name>-<customer name>`. Use the same names for
installation and removal.

### Installer reruns and removal

The installer reuses existing resources when run with the same settings and
updates the federated credential when its issuer changes. It only adds grants;
it does not reconcile desired state like Terraform. Removing subscriptions,
switching between management-group and subscription scope, or setting
`NULLIFY_ENABLE_DIRECTORY_READ=false` leaves previous Reader and Graph grants
in place. To reduce access, remove those grants explicitly, or uninstall using
every previously granted scope and then reinstall with the reduced settings.
Keep a record of all granted scopes. Do not mix this installer with Terraform
management of the same application.

To uninstall, set the original customer/application name and all original
scope settings. Review the application and tenant shown by the script, then
confirm its deletion with its Client ID:

```sh
export NULLIFY_CONFIRM_UNINSTALL="<application Client ID from install.sh>"
./uninstall.sh
```

The uninstaller requires a `nullify-oidc` credential and explicit application-ID
confirmation before any deletion. These checks do not prove the application
was created by this script: Terraform uses the same credential name. For an
application managed by Terraform, use `terraform destroy` instead.

Uninstall removes Reader assignments and connector app settings grants and
definitions at the supplied scopes, then deletes
the application, service principal, federated credential and Graph grants. It
does not discover Reader assignments elsewhere in the tenant. Include every
previously granted subscription; remove any old management-group assignment
separately before uninstalling with subscription scope (or vice versa).
Unlisted assignments can remain as orphaned assignments after the principal
is deleted. A lookup or deletion failure exits nonzero and does not report
successful removal. Rerunning after successful removal exits zero.

## Required inputs

| Input                     | Description                                                               |
| ------------------------- | ------------------------------------------------------------------------- |
| `customer_name`           | Short identifier for your org; appended to the app display name.          |
| `scope`                   | `management_group` (recommended) or `subscriptions`.                      |
| `management_group_id`     | Management group ID. Required for `management_group` scope.               |
| `subscription_ids`        | Subscription GUIDs. Required for `subscriptions` scope.                   |
| `nullify_oidc_issuer_url` | Nullify OIDC issuer (from the console).                                   |
| `nullify_tenant_id`       | **Raw** Nullify tenant id — the module adds the `nullify-tenant:` prefix. |

## Revoking access

Run `terraform destroy` from the `terraform/` directory. This removes the
federated credential, the application/service principal, and the role
assignment. Access is revoked immediately.

## Troubleshooting

- **Verification fails in the console** — confirm the `federated_credential_subject`
  output matches the subject Nullify expects (`nullify-tenant:<your tenant id>`).
  Pasting the prefixed value into `nullify_tenant_id` (double-prefixing) or a
  wrong tenant id is the most common cause; auth fails silently on a subject
  mismatch.
- **`RoleAssignmentExists`** on re-apply — a Reader assignment for this principal
  already exists at that scope; import it or remove the stale one.
