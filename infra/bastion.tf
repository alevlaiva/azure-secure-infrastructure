resource "azurerm_public_ip" "bastion" {
  name                = "pip-bas-lab-dev"
  resource_group_name = data.azurerm_resource_group.lab.name
  location            = data.azurerm_resource_group.lab.location
  allocation_method   = "Static"
  zones               = ["1", "2", "3"]
  sku                 = "Standard"
  tags                = merge(local.common_tags, { role = "public-ip-bastion" })
}

resource "azurerm_bastion_host" "lab" {
  name                = "bas-lab-dev"
  location            = data.azurerm_resource_group.lab.location
  resource_group_name = data.azurerm_resource_group.lab.name
  zones               = ["1", "2", "3"]
  sku                 = "Basic"
  tags                = merge(local.common_tags, { role = "bastion-host" })

  ip_configuration {
    name                 = "bas-conf"
    subnet_id            = azurerm_subnet.bastion.id
    public_ip_address_id = azurerm_public_ip.bastion.id
  }
}

resource "azurerm_network_security_group" "bastion" {
  name                = "nsg-bastion"
  resource_group_name = data.azurerm_resource_group.lab.name
  location            = data.azurerm_resource_group.lab.location
  tags                = merge(local.common_tags, { role = "bastion-nsg" })
}

resource "azurerm_network_security_rule" "bastion" {
  for_each = local.bastion_nsg_rules

  name                        = each.key
  priority                    = each.value.priority
  direction                   = each.value.direction
  access                      = "Allow"
  protocol                    = each.value.protocol
  source_port_range           = "*"
  destination_port_ranges     = each.value.ports
  source_address_prefix       = each.value.source
  destination_address_prefix  = each.value.destination
  resource_group_name         = data.azurerm_resource_group.lab.name
  network_security_group_name = azurerm_network_security_group.bastion.name
}

resource "azurerm_subnet_network_security_group_association" "bastion" {
  subnet_id                 = azurerm_subnet.bastion.id
  network_security_group_id = azurerm_network_security_group.bastion.id

  depends_on = [azurerm_network_security_rule.bastion]
}
