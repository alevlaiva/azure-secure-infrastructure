terraform {
  backend "azurerm" {
    use_azuread_auth     = true
    storage_account_name = "stlabtfstate050201"
    container_name       = "tfstate"
    key                  = "dev_lab.tfstate"
  }
}
