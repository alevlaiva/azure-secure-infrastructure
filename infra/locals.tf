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
    "web-01" = { zone = "1" }
    "web-02" = { zone = "3" }
  }
}
