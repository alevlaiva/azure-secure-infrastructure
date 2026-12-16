locals {
  common_tags = {
    "workload"    = "azure-secure-infra"
    "environment" = "dev"
    "owner"       = "alexander-vladimirov"
    "managed-by"  = "terraform"
    "expires-on"  = "2026-12-24"
  }
}

## Virtual Machines
locals {
  web_vms = {
    "web-01" = { zone = "1", patch_start = "2026-12-17 01:00", patch_recur = "Week Saturday" }
    "web-02" = { zone = "3", patch_start = "2026-12-17 01:00", patch_recur = "Week Sunday" }
  }
}


## Bastion NSG rules (Microsoft's 8 required rules for AzureBastionSubnet)
locals {
  bastion_nsg_rules = {
    # Inbound
    "AllowHttpsInbound" = {
      direction   = "Inbound"
      priority    = 100
      protocol    = "Tcp"
      ports       = ["443"]
      source      = "Internet"
      destination = "*"
    }
    "AllowGatewayManagerInbound" = {
      direction   = "Inbound"
      priority    = 110
      protocol    = "Tcp"
      ports       = ["443"]
      source      = "GatewayManager"
      destination = "*"
    }
    "AllowBastionHostCommunication" = {
      direction   = "Inbound"
      priority    = 120
      protocol    = "*"
      ports       = ["8080", "5701"]
      source      = "VirtualNetwork"
      destination = "VirtualNetwork"
    }
    "AllowAzureLoadBalancerInbound" = {
      direction   = "Inbound"
      priority    = 130
      protocol    = "Tcp"
      ports       = ["443"]
      source      = "AzureLoadBalancer"
      destination = "*"
    }

    # Outbound
    "AllowSshRdpOutbound" = {
      direction   = "Outbound"
      priority    = 100
      protocol    = "*"
      ports       = ["22", "3389"]
      source      = "*"
      destination = "VirtualNetwork"
    }
    "AllowAzureCloudOutbound" = {
      direction   = "Outbound"
      priority    = 110
      protocol    = "Tcp"
      ports       = ["443"]
      source      = "*"
      destination = "AzureCloud"
    }
    "AllowBastionCommunication" = {
      direction   = "Outbound"
      priority    = 120
      protocol    = "*"
      ports       = ["8080", "5701"]
      source      = "VirtualNetwork"
      destination = "VirtualNetwork"
    }
    "AllowHttpOutbound" = {
      direction   = "Outbound"
      priority    = 130
      protocol    = "*"
      ports       = ["80"]
      source      = "*"
      destination = "Internet"
    }
  }
}
