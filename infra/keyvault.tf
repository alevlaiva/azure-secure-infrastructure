data "azurerm_client_config" "current" {
}
resource "azurerm_key_vault" "lab" {
  #checkov:skip=CKV_AZURE_189:Public access needed by Microsoft-hosted agents; Entra ID + RBAC is the barrier (ADR-005)
  #checkov:skip=CKV_AZURE_109:No firewall allowlist, hosted agent IPs are not fixed (ADR-005)
  #checkov:skip=CKV2_AZURE_32:No private endpoint, hosted agents only reach public endpoints (ADR-005)
  name                          = "kv-dev09102026"
  location                      = data.azurerm_resource_group.lab.location
  resource_group_name           = data.azurerm_resource_group.lab.name
  rbac_authorization_enabled    = true
  enabled_for_disk_encryption   = false
  tenant_id                     = data.azurerm_client_config.current.tenant_id
  soft_delete_retention_days    = 7
  purge_protection_enabled      = true
  public_network_access_enabled = true
  sku_name                      = "standard"
  tags                          = merge(local.common_tags, { role = "protect-secrets" })

  lifecycle {
    prevent_destroy = true
  }
}

resource "azurerm_key_vault_certificate" "lab" {
  name         = "certificate-web"
  key_vault_id = azurerm_key_vault.lab.id
  tags         = merge(local.common_tags, { role = "certificate" })

  certificate_policy {
    issuer_parameters {
      name = "Self"
    }

    key_properties {
      exportable = true
      key_size   = 2048
      key_type   = "RSA"
      reuse_key  = false
    }

    lifetime_action {
      action {
        action_type = "AutoRenew"
      }

      trigger {
        days_before_expiry = 30
      }
    }

    secret_properties {
      content_type = "application/x-pem-file"
    }

    x509_certificate_properties {
      extended_key_usage = ["1.3.6.1.5.5.7.3.1"]

      key_usage = [
        "digitalSignature",
        "keyEncipherment"
      ]
      subject            = "CN=Alexander-dev-lab"
      validity_in_months = 12
    }
  }

  lifecycle {
    prevent_destroy = true
  }
}
