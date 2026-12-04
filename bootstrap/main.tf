resource "azurerm_resource_group" "tfstate" {
  name     = "rg-tfstate"
  location = "spaincentral"
  tags     = merge(local.common_tags, { role = "tfstate" })
}

resource "azurerm_storage_account" "tfstate" {
  name                            = "stlabtfstate050201"
  resource_group_name             = azurerm_resource_group.tfstate.name
  location                        = azurerm_resource_group.tfstate.location
  account_tier                    = "Standard"
  account_replication_type        = "ZRS"
  https_traffic_only_enabled      = true
  min_tls_version                 = "TLS1_2"
  allow_nested_items_to_be_public = false
  shared_access_key_enabled       = false
  blob_properties {
    versioning_enabled = true

    delete_retention_policy {
      days = 7
    }

    container_delete_retention_policy {
      days = 7
    }
  }
  tags = merge(local.common_tags, { role = "tfstate-storage" })
  lifecycle {
    prevent_destroy = true

  }
}