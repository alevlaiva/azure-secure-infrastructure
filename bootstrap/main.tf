resource "azurerm_resource_group" "tfstate" {
  name     = "rg-tfstate"
  location = "spaincentral"
  tags     = merge(local.common_tags, { role = "tfstate" })
}
