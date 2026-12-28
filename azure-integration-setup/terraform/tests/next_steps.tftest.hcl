mock_provider "azuread" {
  mock_resource "azuread_application" {
    defaults = { id = "/applications/00000000-0000-0000-0000-000000000001", client_id = "00000000-0000-0000-0000-000000000001" }
  }
}
mock_provider "azurerm" {}

variables {
  customer_name           = "example"
  management_group_id     = "example"
  nullify_oidc_issuer_url = "https://issuer.example.org"
  nullify_tenant_id       = "example"
}

run "default_access_is_read_only" {
  command = plan
  assert {
    condition     = strcontains(output.next_steps, "read-only") && !strcontains(output.next_steps, "credentials, which can deploy code")
    error_message = "The default grant must be described as read-only."
  }
}

run "app_settings_access_discloses_credentials" {
  command = plan
  variables { enable_app_settings_read = true }
  assert {
    condition     = !strcontains(output.next_steps, "read-only") && strcontains(output.next_steps, "credentials, which can deploy code")
    error_message = "The app settings grant must disclose publishing credentials and must not be described as read-only."
  }
}
