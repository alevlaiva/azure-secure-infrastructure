data "azurerm_resource_group" "lab" {
  name = "rg-lab-dev"
}

resource "azurerm_virtual_network" "lab" {
  name                = "vnet-lab"
  location            = data.azurerm_resource_group.lab.location
  resource_group_name = data.azurerm_resource_group.lab.name
  address_space       = ["10.10.0.0/16"]
  tags                = merge(local.common_tags, { role = "network" })

}

resource "azurerm_subnet" "app" {
  name                            = "snet-app"
  resource_group_name             = data.azurerm_resource_group.lab.name
  virtual_network_name            = azurerm_virtual_network.lab.name
  address_prefixes                = ["10.10.1.0/24"]
  default_outbound_access_enabled = false
}

resource "azurerm_network_security_group" "app" {
  name                = "nsg-app"
  location            = data.azurerm_resource_group.lab.location
  resource_group_name = data.azurerm_resource_group.lab.name
  tags                = merge(local.common_tags, { role = "network" })
}

resource "azurerm_network_security_rule" "allow_https_inbound" {
  name                         = "Allow-HTTPS-Inbound"
  priority                     = 100
  direction                    = "Inbound"
  access                       = "Allow"
  protocol                     = "Tcp"
  source_port_range            = "*"
  destination_port_range       = "443"
  source_address_prefix        = "Internet"
  destination_address_prefixes = azurerm_subnet.app.address_prefixes
  resource_group_name          = data.azurerm_resource_group.lab.name
  network_security_group_name  = azurerm_network_security_group.app.name
}

## Bastion rules

resource "azurerm_network_security_rule" "allow_ssh_from_bastion" {
  name                         = "Allow-SSH-From-Bastion"
  priority                     = 110
  direction                    = "Inbound"
  access                       = "Allow"
  protocol                     = "Tcp"
  source_port_range            = "*"
  destination_port_range       = "22"
  source_address_prefixes      = azurerm_subnet.bastion.address_prefixes
  destination_address_prefixes = azurerm_subnet.app.address_prefixes
  resource_group_name          = data.azurerm_resource_group.lab.name
  network_security_group_name  = azurerm_network_security_group.app.name
}

resource "azurerm_network_security_rule" "deny_ssh_from_vnet" {
  name                         = "Deny-SSH-From-Vnet"
  priority                     = 120
  direction                    = "Inbound"
  access                       = "Deny"
  protocol                     = "Tcp"
  source_port_range            = "*"
  destination_port_range       = "22"
  source_address_prefix        = "VirtualNetwork"
  destination_address_prefixes = azurerm_subnet.app.address_prefixes
  resource_group_name          = data.azurerm_resource_group.lab.name
  network_security_group_name  = azurerm_network_security_group.app.name
}

resource "azurerm_subnet_network_security_group_association" "app" {
  subnet_id                 = azurerm_subnet.app.id
  network_security_group_id = azurerm_network_security_group.app.id
}

## Bastion resources

resource "azurerm_subnet" "bastion" {
  name                            = "AzureBastionSubnet"
  resource_group_name             = data.azurerm_resource_group.lab.name
  virtual_network_name            = azurerm_virtual_network.lab.name
  address_prefixes                = ["10.10.2.0/26"]
  default_outbound_access_enabled = false
}

