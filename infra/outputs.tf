output "staging_acr_name" {
  value = azurerm_container_registry.staging.name
}

output "prod_acr_name" {
  value = azurerm_container_registry.prod.name
}

output "staging_client_id" {
  value = azuread_application.staging.client_id
}

output "prod_client_id" {
  value = azuread_application.prod.client_id
}

output "tenant_id" {
  value = data.azurerm_client_config.current.tenant_id
}

output "subscription_id" {
  value = data.azurerm_client_config.current.subscription_id
}
