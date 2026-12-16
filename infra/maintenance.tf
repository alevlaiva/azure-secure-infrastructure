resource "azurerm_maintenance_configuration" "vms" {
  for_each            = local.web_vms
  name                = "mc-${each.key}-lab-dev"
  resource_group_name = data.azurerm_resource_group.lab.name
  location            = data.azurerm_resource_group.lab.location
  scope               = "InGuestPatch"
  tags                = merge(local.common_tags, { role = "patching" })

  window {
    start_date_time = each.value.patch_start
    duration        = "02:30"
    time_zone       = "Romance Standard Time"
    recur_every     = each.value.patch_recur
  }

  install_patches {
    reboot = "IfRequired"
    linux {
      classifications_to_include = ["Critical", "Security"]
    }
  }

  in_guest_user_patch_mode = "User"
}

resource "azurerm_maintenance_assignment_virtual_machine" "vms" {
  for_each                     = local.web_vms
  location                     = data.azurerm_resource_group.lab.location
  maintenance_configuration_id = azurerm_maintenance_configuration.vms[each.key].id
  virtual_machine_id           = azurerm_linux_virtual_machine.web[each.key].id
}
