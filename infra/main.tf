locals {
  github_oidc_subject_prefix = "repo:${replace(var.github_repository, "/", "@${var.github_organization_id}/")}@${var.github_repository_id}"
}

resource "azurerm_resource_group" "main" {
  name     = "rg-container-pipeline-${var.yourname}"
  location = var.location
  tags     = var.tags
}

resource "azurerm_container_registry" "staging" {
  name                = "acrstaging${var.yourname}"
  resource_group_name = azurerm_resource_group.main.name
  location            = var.location
  sku                 = "Basic"
  admin_enabled       = false
  tags                = var.tags
}

resource "azurerm_container_registry" "prod" {
  name                = "acrprod${var.yourname}"
  resource_group_name = azurerm_resource_group.main.name
  location            = var.location
  sku                 = "Basic"
  admin_enabled       = false
  tags                = var.tags
}

resource "azuread_application" "staging" {
  display_name = "sp-acr-staging-${var.yourname}"
  owners       = [data.azuread_client_config.current.object_id]
}

resource "azuread_service_principal" "staging" {
  client_id                    = azuread_application.staging.client_id
  app_role_assignment_required = false
  owners                       = [data.azuread_client_config.current.object_id]
}

resource "azuread_application_federated_identity_credential" "staging" {
  application_id = azuread_application.staging.id
  display_name   = "github-actions-staging"
  description    = "GitHub Actions OIDC for staging"
  audiences      = ["api://AzureADTokenExchange"]
  issuer         = "https://token.actions.githubusercontent.com"
  subject        = "${local.github_oidc_subject_prefix}:environment:staging"
}

resource "azuread_service_principal_password" "staging" {
  service_principal_id = azuread_service_principal.staging.object_id
  rotate_when_changed  = { rotation_id = "v1" }
}

resource "azurerm_role_assignment" "staging_push" {
  scope                = azurerm_container_registry.staging.id
  role_definition_name = "AcrPush"
  principal_id         = azuread_service_principal.staging.object_id
}

# Staging SP also needs AcrPull on staging so the scan job can pull the image back
resource "azurerm_role_assignment" "staging_pull" {
  scope                = azurerm_container_registry.staging.id
  role_definition_name = "AcrPull"
  principal_id         = azuread_service_principal.staging.object_id
}

resource "azuread_application" "prod" {
  display_name = "sp-acr-prod-${var.yourname}"
  owners       = [data.azuread_client_config.current.object_id]
}

resource "azuread_service_principal" "prod" {
  client_id                    = azuread_application.prod.client_id
  app_role_assignment_required = false
  owners                       = [data.azuread_client_config.current.object_id]
}

resource "azuread_application_federated_identity_credential" "prod" {
  application_id = azuread_application.prod.id
  display_name   = "github-actions-production"
  description    = "GitHub Actions OIDC for production"
  audiences      = ["api://AzureADTokenExchange"]
  issuer         = "https://token.actions.githubusercontent.com"
  subject        = "${local.github_oidc_subject_prefix}:environment:production"
}

resource "azuread_service_principal_password" "prod" {
  service_principal_id = azuread_service_principal.prod.object_id
  rotate_when_changed  = { rotation_id = "v1" }
}

resource "azurerm_role_assignment" "prod_push" {
  scope                = azurerm_container_registry.prod.id
  role_definition_name = "AcrPush"
  principal_id         = azuread_service_principal.prod.object_id
}

resource "azurerm_role_assignment" "prod_import" {
  scope                = azurerm_container_registry.prod.id
  role_definition_name = "Container Registry Data Importer and Data Reader"
  principal_id         = azuread_service_principal.prod.object_id
}

# Prod SP needs import and read access on staging for az acr import
resource "azurerm_role_assignment" "prod_staging_import" {
  scope                = azurerm_container_registry.staging.id
  role_definition_name = "Container Registry Data Importer and Data Reader"
  principal_id         = azuread_service_principal.prod.object_id
}