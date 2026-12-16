resource "azurerm_network_interface" "web" {
  for_each = local.web_vms
  name     = "nic-${each.key}"

  location            = data.azurerm_resource_group.lab.location
  resource_group_name = data.azurerm_resource_group.lab.name
  tags                = merge(local.common_tags, { role = "network" })

  ip_configuration {
    name                          = "private"
    subnet_id                     = azurerm_subnet.app.id
    private_ip_address_allocation = "Dynamic"
  }
}

resource "azurerm_linux_virtual_machine" "web" {
  #checkov:skip=CKV_AZURE_50:Extensions are required for Key Vault certificate sync, Entra ID login and Azure Monitor Agent
  for_each = local.web_vms
  name     = "vm-${each.key}"

  resource_group_name                                    = data.azurerm_resource_group.lab.name
  location                                               = data.azurerm_resource_group.lab.location
  size                                                   = "Standard_B2ls_v2"
  zone                                                   = each.value.zone
  admin_username                                         = "admin-alex"
  disable_password_authentication                        = true
  patch_mode                                             = "AutomaticByPlatform"
  patch_assessment_mode                                  = "AutomaticByPlatform"
  bypass_platform_safety_checks_on_user_schedule_enabled = true


  custom_data = base64encode(templatefile("${path.module}/cloud-init/web.yaml", {
    vault_name = azurerm_key_vault.lab.name
    cert_name  = azurerm_key_vault_certificate.lab.name
  }))
  network_interface_ids = [
    azurerm_network_interface.web[each.key].id,
  ]
  tags = merge(local.common_tags, { role = "compute" })

  identity {
    type         = "SystemAssigned, UserAssigned"
    identity_ids = [data.azurerm_user_assigned_identity.web.id]
  }
  admin_ssh_key {
    username   = "admin-alex"
    public_key = data.azurerm_ssh_public_key.lab.public_key
  }

  os_disk {
    caching              = "ReadWrite"
    storage_account_type = "StandardSSD_LRS"
  }

  source_image_reference {
    publisher = "Canonical"
    offer     = "ubuntu-24_04-lts"
    sku       = "server"
    version   = "latest"
  }

  depends_on = [azurerm_network_interface_backend_address_pool_association.web, azurerm_lb_outbound_rule.lab]
}

resource "azurerm_virtual_machine_extension" "aad_login" {
  for_each                   = local.web_vms
  virtual_machine_id         = azurerm_linux_virtual_machine.web[each.key].id
  name                       = "AADSSHLoginForLinux"
  publisher                  = "Microsoft.Azure.ActiveDirectory"
  type                       = "AADSSHLoginForLinux"
  type_handler_version       = "1.0"
  auto_upgrade_minor_version = true
  tags                       = merge(local.common_tags, { role = "extension" })
}

resource "azurerm_virtual_machine_extension" "kv_cert" {
  for_each                   = local.web_vms
  virtual_machine_id         = azurerm_linux_virtual_machine.web[each.key].id
  name                       = "KeyVaultForLinux"
  publisher                  = "Microsoft.Azure.KeyVault"
  type                       = "KeyVaultForLinux"
  type_handler_version       = "4.0"
  auto_upgrade_minor_version = true
  tags                       = merge(local.common_tags, { role = "extension" })

  settings = jsonencode({
    secretsManagementSettings = {
      pollingIntervalInS   = "3600"
      observedCertificates = [{ url = azurerm_key_vault_certificate.lab.versionless_secret_id }]
    }
    authenticationSettings = {
      msiEndpoint = "http://169.254.169.254/metadata/identity"
      msiClientId = data.azurerm_user_assigned_identity.web.client_id
    }
  })
}
