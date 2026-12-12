resource "azurerm_public_ip" "lb" {
  name                = "pip-lb-lab-dev"
  resource_group_name = data.azurerm_resource_group.lab.name
  location            = data.azurerm_resource_group.lab.location
  allocation_method   = "Static"
  zones               = ["1", "2", "3"]
  sku                 = "Standard"
  tags                = merge(local.common_tags, { role = "public-ip" })
}

resource "azurerm_lb" "lab" {
  name                = "lb-lab-dev"
  location            = data.azurerm_resource_group.lab.location
  resource_group_name = data.azurerm_resource_group.lab.name
  sku                 = "Standard"
  tags                = merge(local.common_tags, { role = "load-balancer" })

  frontend_ip_configuration {
    name                 = "fe-public"
    public_ip_address_id = azurerm_public_ip.lb.id
  }
}

resource "azurerm_lb_backend_address_pool" "lab" {
  loadbalancer_id = azurerm_lb.lab.id
  name            = "pool-web"
}

resource "azurerm_lb_probe" "lab" {
  loadbalancer_id = azurerm_lb.lab.id
  name            = "probe-https"
  port            = 443
  protocol        = "Https"
  request_path    = "/"
}

resource "azurerm_lb_rule" "lab" {
  loadbalancer_id                = azurerm_lb.lab.id
  name                           = "rule-https"
  protocol                       = "Tcp"
  frontend_port                  = 443
  backend_port                   = 443
  frontend_ip_configuration_name = "fe-public"
  backend_address_pool_ids       = [azurerm_lb_backend_address_pool.lab.id]
  probe_id                       = azurerm_lb_probe.lab.id
  disable_outbound_snat          = true
}

resource "azurerm_lb_outbound_rule" "lab" {
  name                    = "rule-outbound"
  loadbalancer_id         = azurerm_lb.lab.id
  protocol                = "All"
  backend_address_pool_id = azurerm_lb_backend_address_pool.lab.id
  idle_timeout_in_minutes = 4

  frontend_ip_configuration {
    name = "fe-public"
  }
}

resource "azurerm_network_interface_backend_address_pool_association" "web" {
  for_each = local.web_vms

  network_interface_id    = azurerm_network_interface.web[each.key].id
  ip_configuration_name   = "private"
  backend_address_pool_id = azurerm_lb_backend_address_pool.lab.id
}
