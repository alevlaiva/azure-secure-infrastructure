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
  public_network_access           = "Enabled"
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

resource "azurerm_storage_container" "tfstate" {
  name                  = "tfstate"
  storage_account_id    = azurerm_storage_account.tfstate.id
  container_access_type = "private"
  lifecycle {
    prevent_destroy = true
  }
}

resource "azurerm_resource_group" "lab" {
  name     = "rg-lab-dev"
  location = "spaincentral"
  tags     = merge(local.common_tags, { role = "lab-workload" })
}

resource "azurerm_user_assigned_identity" "pipeline" {
  location            = azurerm_resource_group.tfstate.location
  name                = "id-pipeline"
  resource_group_name = azurerm_resource_group.tfstate.name
  tags                = merge(local.common_tags, { role = "pipeline-identity" })
}


resource "azurerm_role_assignment" "pipeline" {
  scope                = azurerm_resource_group.lab.id
  role_definition_name = "Contributor"
  principal_id         = azurerm_user_assigned_identity.pipeline.principal_id
  principal_type       = "ServicePrincipal"
}

resource "azurerm_role_assignment" "tfstate" {
  scope                = azurerm_storage_container.tfstate.id
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = azurerm_user_assigned_identity.pipeline.principal_id
  principal_type       = "ServicePrincipal"
}


resource "azurerm_user_assigned_identity" "web" {
  name                = "id-web"
  resource_group_name = azurerm_resource_group.lab.name
  location            = azurerm_resource_group.lab.location
  tags                = merge(local.common_tags, { role = "web-identity" })
}

resource "azurerm_role_assignment" "kv_secrets_web" {
  scope                = azurerm_resource_group.lab.id
  role_definition_name = "Key Vault Secrets User"
  principal_id         = azurerm_user_assigned_identity.web.principal_id
  principal_type       = "ServicePrincipal"
}

resource "azurerm_role_assignment" "kv_certs_pipeline" {
  scope                = azurerm_resource_group.lab.id
  role_definition_name = "Key Vault Certificates Officer"
  principal_id         = azurerm_user_assigned_identity.pipeline.principal_id
  principal_type       = "ServicePrincipal"
}

resource "azurerm_role_assignment" "vm_administrator_login" {
  scope                = azurerm_resource_group.lab.id
  role_definition_name = "Virtual Machine Administrator Login"
  principal_id         = data.azurerm_client_config.current.object_id
  principal_type       = "User"
}
resource "azurerm_federated_identity_credential" "pipeline" {
  name                      = "fic-sc-azure-lab-dev"
  audience                  = ["api://AzureADTokenExchange"]
  issuer                    = var.federation_issuer
  user_assigned_identity_id = azurerm_user_assigned_identity.pipeline.id
  subject                   = var.federation_subject
}

resource "azurerm_management_lock" "tfstate" {
  name       = "lock-rg-tfstate"
  scope      = azurerm_resource_group.tfstate.id
  lock_level = "CanNotDelete"
  notes      = "Protects remote state and the pipeline identity from accidental deletion"
}
resource "azurerm_ssh_public_key" "lab" {
  name                = "lab-dev-key"
  resource_group_name = azurerm_resource_group.lab.name
  location            = azurerm_resource_group.lab.location
  public_key          = file(pathexpand("~/.ssh/azure-lab-breakglass.pub"))
  tags                = merge(local.common_tags, { role = "public-ssh-key" })
}

resource "azurerm_user_assigned_identity" "logic_app" {
  name                = "id-logic"
  resource_group_name = azurerm_resource_group.lab.name
  location            = azurerm_resource_group.lab.location
  tags                = merge(local.common_tags, { role = "logic-identity" })
}

resource "azurerm_role_assignment" "logic_app" {
  scope                = azurerm_resource_group.lab.id
  role_definition_name = "Key Vault Secrets User"
  principal_id         = azurerm_user_assigned_identity.logic_app.principal_id
  principal_type       = "ServicePrincipal"
}
