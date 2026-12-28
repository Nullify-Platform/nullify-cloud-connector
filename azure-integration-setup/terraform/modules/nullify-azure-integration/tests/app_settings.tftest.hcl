mock_provider "azuread" {
  mock_resource "azuread_application" {
    defaults = { id = "/applications/00000000-0000-0000-0000-000000000001", client_id = "00000000-0000-0000-0000-000000000001" }
  }
  mock_resource "azuread_service_principal" {
    defaults = { object_id = "00000000-0000-0000-0000-000000000002" }
  }
}
mock_provider "azurerm" {
  mock_resource "azurerm_role_definition" {
    defaults = { role_definition_resource_id = "/subscriptions/00000000-0000-0000-0000-000000000003/providers/Microsoft.Authorization/roleDefinitions/00000000-0000-0000-0000-000000000004" }
  }
}

variables {
  customer_name           = "example"
  management_group_id     = "example"
  nullify_oidc_issuer_url = "https://issuer.example.org"
  nullify_tenant_id       = "example"
}

run "default_off" {
  command = plan
  assert {
    condition     = length(azurerm_role_definition.app_settings) == 0 && length(azurerm_role_assignment.app_settings) == 0
    error_message = "Sensitive configuration access requires explicit consent."
  }
}

run "management_group" {
  variables { enable_app_settings_read = true }
  assert {
    condition = length(azurerm_role_assignment.app_settings) == 1 && alltrue([
      for scope, role in azurerm_role_definition.app_settings :
      scope == azurerm_role_assignment.reader_management_group[0].scope &&
      role.scope == scope && toset(role.assignable_scopes) == toset([scope]) &&
      length(role.permissions) == 1 &&
      toset(one(role.permissions).actions) == toset(["Microsoft.Web/sites/config/list/action", "Microsoft.Web/sites/slots/config/list/action"]) &&
      azurerm_role_assignment.app_settings[scope].principal_id == azuread_service_principal.nullify_cloud_connector.object_id
    ])
    error_message = "Only the two configuration actions may be granted at the Reader scope."
  }
}

run "subscriptions" {
  command = plan
  variables {
    enable_app_settings_read = true
    scope                    = "subscriptions"
    subscription_ids         = ["00000000-0000-0000-0000-000000000003", "00000000-0000-0000-0000-000000000005"]
  }
  assert {
    condition = length(azurerm_role_assignment.app_settings) == 2 && alltrue([
      for reader in azurerm_role_assignment.reader_subscription :
      azurerm_role_assignment.app_settings[reader.scope].scope == reader.scope
    ])
    error_message = "Each subscription needs its own assignment."
  }
}

run "mixed_case_subscription" {
  command = plan
  variables {
    enable_app_settings_read = true
    scope                    = "subscriptions"
    subscription_ids         = ["ABCDEF12-1111-1111-1111-111111111111", "abcdef12-1111-1111-1111-111111111111"]
  }
  assert {
    condition = (
      keys(azurerm_role_definition.app_settings) == ["/subscriptions/abcdef12-1111-1111-1111-111111111111"] &&
      keys(azurerm_role_assignment.app_settings) == ["/subscriptions/abcdef12-1111-1111-1111-111111111111"]
    )
    error_message = "Case variants of a subscription ID must share one settings role and assignment."
  }
}
