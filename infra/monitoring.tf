resource "azurerm_log_analytics_workspace" "lab" {
  name                         = "law-lab-dev"
  location                     = data.azurerm_resource_group.lab.location
  resource_group_name          = data.azurerm_resource_group.lab.name
  sku                          = "PerGB2018"
  retention_in_days            = 30
  local_authentication_enabled = false
  tags                         = merge(local.common_tags, { role = "logs" })
}
