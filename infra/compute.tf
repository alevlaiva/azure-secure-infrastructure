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

  resource_group_name             = data.azurerm_resource_group.lab.name
  location                        = data.azurerm_resource_group.lab.location
  size                            = "Standard_B2ls_v2"
  zone                            = each.value.zone
  admin_username                  = "admin-alex"
  disable_password_authentication = true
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
}
