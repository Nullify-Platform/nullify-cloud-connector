locals {
  reader_scopes = concat(
    azurerm_role_assignment.reader_management_group[*].scope,
    [for reader in azurerm_role_assignment.reader_subscription : lower(reader.scope)]
  )
}

resource "azurerm_role_definition" "app_settings" {
  for_each = var.enable_app_settings_read ? toset(local.reader_scopes) : toset([])

  name              = "Nullify App Settings ${azuread_application.nullify_cloud_connector.client_id} ${uuidv5("url", each.key)}"
  scope             = each.key
  assignable_scopes = [each.key]
  description       = "Read App Service and Function App settings, connection strings and publishing credentials, including deployment slots."

  permissions {
    actions = [
      "Microsoft.Web/sites/config/list/action",
      "Microsoft.Web/sites/slots/config/list/action",
    ]
  }
}

resource "azurerm_role_assignment" "app_settings" {
  for_each = azurerm_role_definition.app_settings

  scope              = each.key
  role_definition_id = each.value.role_definition_resource_id
  principal_id       = azuread_service_principal.nullify_cloud_connector.object_id
}
