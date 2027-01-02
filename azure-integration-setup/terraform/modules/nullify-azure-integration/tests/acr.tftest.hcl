mock_provider "azurerm" {}
mock_provider "azuread" {
  mock_resource "azuread_application" {
    defaults = { id = "/applications/00000000-0000-0000-0000-000000000001", client_id = "00000000-0000-0000-0000-000000000001" }
  }
  mock_resource "azuread_service_principal" {
    defaults = {
      object_id = "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa"
    }
  }
  mock_data "azuread_service_principal" {
    defaults = {
      object_id = "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb"
      app_role_ids = {
        "Directory.Read.All" = "cccccccc-cccc-cccc-cccc-cccccccccccc"
        "Policy.Read.All"    = "dddddddd-dddd-dddd-dddd-dddddddddddd"
      }
    }
  }
}

variables {
  customer_name           = "example"
  nullify_tenant_id       = "example"
  nullify_oidc_issuer_url = "https://issuer.example.org"
  management_group_id     = "example"
  subscription_ids = [
    "11111111-1111-1111-1111-111111111111",
    "22222222-2222-2222-2222-222222222222",
  ]
}

run "default_reader_only" {
  command = plan
  assert {
    condition     = length(azurerm_role_assignment.acr_pull) == 0 && azurerm_role_assignment.reader_management_group[0].role_definition_name == "Reader"
    error_message = "Default management group access must remain Reader only."
  }
}

run "directory_only" {
  command = plan
  variables {
    scope                      = "subscriptions"
    enable_directory_read      = true
    enable_acr_image_inventory = false
  }
  assert {
    condition = (length(azurerm_role_assignment.acr_pull) == 0 &&
      length(azurerm_role_assignment.reader_subscription) == 2 &&
      length(azuread_app_role_assignment.directory_read_all) == 1 &&
    length(azuread_app_role_assignment.policy_read_all) == 1)
    error_message = "Directory access must work independently of registry access."
  }
}

run "management_group" {
  command = apply
  variables {
    enable_acr_image_inventory = true
  }
  assert {
    condition = (length(azurerm_role_assignment.acr_pull) == 1 &&
      alltrue([for grant in azurerm_role_assignment.acr_pull :
        grant.scope == "/providers/Microsoft.Management/managementGroups/example" &&
        grant.role_definition_name == "AcrPull" &&
        grant.principal_id == azuread_service_principal.nullify_cloud_connector.object_id
      ]) &&
      length(azurerm_role_assignment.app_settings) == 0 &&
      length(azuread_app_role_assignment.directory_read_all) == 0 &&
    length(azuread_app_role_assignment.policy_read_all) == 0)
    error_message = "Grant only AcrPull at the management group alongside Reader."
  }
}

run "subscriptions" {
  command = apply
  variables {
    scope                      = "subscriptions"
    enable_acr_image_inventory = true
  }
  assert {
    condition = (length(azurerm_role_assignment.acr_pull) == 2 &&
      alltrue([for id in var.subscription_ids :
        azurerm_role_assignment.acr_pull["/subscriptions/${id}"].scope == azurerm_role_assignment.reader_subscription[id].scope &&
        azurerm_role_assignment.acr_pull["/subscriptions/${id}"].principal_id == azuread_service_principal.nullify_cloud_connector.object_id &&
        azurerm_role_assignment.acr_pull["/subscriptions/${id}"].role_definition_name == "AcrPull"
    ]))
    error_message = "Grant AcrPull to the connector once per selected subscription."
  }
}

run "mixed_case_subscription" {
  command = plan
  variables {
    scope                      = "subscriptions"
    enable_acr_image_inventory = true
    subscription_ids = [
      "ABCDEF12-1111-1111-1111-111111111111",
      "abcdef12-1111-1111-1111-111111111111",
    ]
  }
  assert {
    condition = (
      keys(azurerm_role_assignment.acr_pull) == ["/subscriptions/abcdef12-1111-1111-1111-111111111111"] &&
      toset(keys(azurerm_role_assignment.reader_subscription)) == toset(var.subscription_ids)
    )
    error_message = "Case variants must share one AcrPull grant and keep the original Reader keys."
  }
}
