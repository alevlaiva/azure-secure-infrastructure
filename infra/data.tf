data "azurerm_user_assigned_identity" "web" {
  name                = "id-web"
  resource_group_name = data.azurerm_resource_group.lab.name
}

data "azurerm_ssh_public_key" "lab" {
  name                = "lab-dev-key"
  resource_group_name = data.azurerm_resource_group.lab.name
}
