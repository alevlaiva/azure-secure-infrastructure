data "azurerm_client_config" "current" {
}

output "pipeline_client_id" {
  value = azurerm_user_assigned_identity.pipeline.client_id
}

output "subscription_id" {
  value = data.azurerm_client_config.current.subscription_id
}

output "tenant_id" {
  value = data.azurerm_client_config.current.tenant_id
}

output "tfstate_rg_name" {
  value = azurerm_resource_group.tfstate.name
}

output "storage_account_name" {
  value = azurerm_storage_account.tfstate.name
}

output "container_name" {
  value = azurerm_storage_container.tfstate.name
}

output "id_web_id" {
  value = azurerm_user_assigned_identity.web.id
}

output "id_web_client_id" {
  value = azurerm_user_assigned_identity.web.client_id
}
