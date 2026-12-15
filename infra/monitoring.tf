resource "azurerm_log_analytics_workspace" "lab" {
  name                         = "law-lab-dev"
  location                     = data.azurerm_resource_group.lab.location
  resource_group_name          = data.azurerm_resource_group.lab.name
  sku                          = "PerGB2018"
  retention_in_days            = 30
  local_authentication_enabled = false
  tags                         = merge(local.common_tags, { role = "logs" })
}

resource "azurerm_monitor_diagnostic_setting" "key_vault" {
  name                       = "diagnostic-settings-to-LAW"
  target_resource_id         = azurerm_key_vault.lab.id
  log_analytics_workspace_id = azurerm_log_analytics_workspace.lab.id

  enabled_log {
    category = "AuditEvent"
  }

  enabled_metric {
    category = "AllMetrics"
  }
}

resource "azurerm_monitor_action_group" "lab" {
  name                = "ag-lab-dev"
  resource_group_name = data.azurerm_resource_group.lab.name
  short_name          = "ag-lab-dev"
  tags                = merge(local.common_tags, { role = "alerts" })

  email_receiver {
    name                    = "sendtoadmin"
    email_address           = var.alert_email
    use_common_alert_schema = true
  }

  logic_app_receiver {
    name                    = "slack"
    callback_url            = azurerm_logic_app_trigger_http_request.slack.callback_url
    resource_id             = azurerm_logic_app_workflow.slack.id
    use_common_alert_schema = true
  }
}

# One web VM down: the site still serves from the other one (degraded).
resource "azurerm_monitor_metric_alert" "health_probe" {
  name                = "alert-lb-probe-lab-dev"
  resource_group_name = data.azurerm_resource_group.lab.name
  scopes              = [azurerm_lb.lab.id]
  description         = "A web VM is failing the HTTPS health probe (per backend IP, 5-minute average below 95%)."
  severity            = 2
  tags                = merge(local.common_tags, { role = "alerts" })

  criteria {
    metric_namespace = "Microsoft.Network/loadBalancers"
    metric_name      = "DipAvailability"
    aggregation      = "Average"
    operator         = "LessThan"
    threshold        = 95

    dimension {
      name     = "BackendIPAddress"
      operator = "Include"
      values   = ["*"]
    }
  }

  action {
    action_group_id = azurerm_monitor_action_group.lab.id
  }
}

# Both web VMs down: the load-balancing rule serves nothing (outage).
resource "azurerm_monitor_metric_alert" "data_path" {
  name                = "alert-lb-datapath-lab-dev"
  resource_group_name = data.azurerm_resource_group.lab.name
  scopes              = [azurerm_lb.lab.id]
  description         = "The load-balancing rule is not serving traffic: no healthy web VM behind the frontend."
  severity            = 0
  tags                = merge(local.common_tags, { role = "alerts" })

  criteria {
    metric_namespace = "Microsoft.Network/loadBalancers"
    metric_name      = "VipAvailability"
    aggregation      = "Average"
    operator         = "LessThanOrEqual"
    threshold        = 0

    dimension {
      name     = "FrontendIPAddress"
      operator = "Include"
      values   = ["*"]
    }

    dimension {
      name     = "FrontendPort"
      operator = "Include"
      values   = ["*"]
    }
  }

  action {
    action_group_id = azurerm_monitor_action_group.lab.id
  }
}

resource "azurerm_virtual_machine_extension" "azure_monitor" {
  for_each                  = local.web_vms
  virtual_machine_id        = azurerm_linux_virtual_machine.web[each.key].id
  name                      = "AzureMonitorLinuxAgent"
  type                      = "AzureMonitorLinuxAgent"
  type_handler_version      = "1.46"
  automatic_upgrade_enabled = true
  publisher                 = "Microsoft.Azure.Monitor"
  tags                      = merge(local.common_tags, { role = "extension" })

  settings = jsonencode({
    authentication = {
      managedIdentity = {
        "identifier-name"  = "mi_res_id"
        "identifier-value" = data.azurerm_user_assigned_identity.web.id
      }
    }
  })
}

resource "azurerm_monitor_activity_log_alert" "roles" {
  name                = "alert-rbac-write-lab-dev"
  resource_group_name = data.azurerm_resource_group.lab.name
  location            = "global"
  scopes              = [data.azurerm_resource_group.lab.id]
  description         = "Role creations are only expected via bootstrap so anything else must be investigated."
  tags                = merge(local.common_tags, { role = "alerts" })

  criteria {
    operation_name = "Microsoft.Authorization/roleAssignments/write"
    category       = "Administrative"
    status         = "Succeeded"
  }

  action {
    action_group_id = azurerm_monitor_action_group.lab.id
  }
}

resource "azurerm_monitor_data_collection_rule" "vms" {
  name                = "dcr-web-lab-dev"
  location            = data.azurerm_resource_group.lab.location
  description         = " auth logs for SSH/sudo auditing, system warnings, and CPU/RAM/disk/load."
  kind                = "Linux"
  tags                = merge(local.common_tags, { role = "monitoring" })
  resource_group_name = data.azurerm_resource_group.lab.name

  destinations {
    log_analytics {
      workspace_resource_id = azurerm_log_analytics_workspace.lab.id
      name                  = "law-lab-dev"
    }
  }

  data_sources {
    syslog {
      facility_names = ["auth", "authpriv"]
      log_levels     = ["Info", "Notice", "Warning", "Error", "Critical", "Alert", "Emergency"]
      name           = "vms-datasource-syslog-auth"
      streams        = ["Microsoft-Syslog"]
    }

    syslog {
      facility_names = ["daemon", "kern", "syslog"]
      log_levels     = ["Warning", "Error", "Critical", "Alert", "Emergency"]
      name           = "vms-datasource-syslog-system"
      streams        = ["Microsoft-Syslog"]
    }

    performance_counter {
      name                          = "performance-counter-vms"
      streams                       = ["Microsoft-Perf"]
      sampling_frequency_in_seconds = 60
      counter_specifiers = [
        "Processor(*)\\% Processor Time",
        "Memory(*)\\% Used Memory",
        "Logical Disk(*)\\% Used Space",
        "System(*)\\Load1",
      ]
    }
  }

  data_flow {
    streams      = ["Microsoft-Syslog", "Microsoft-Perf"]
    destinations = ["law-lab-dev"]
  }
}

resource "azurerm_monitor_data_collection_rule_association" "dcr_vms" {
  for_each                = local.web_vms
  target_resource_id      = azurerm_linux_virtual_machine.web[each.key].id
  data_collection_rule_id = azurerm_monitor_data_collection_rule.vms.id
  name                    = "dcra-${each.key}"
}

resource "azurerm_monitor_activity_log_alert" "lb_status" {
  name                = "alert-lb-health-lab-dev"
  resource_group_name = data.azurerm_resource_group.lab.name
  location            = "global"
  scopes              = [azurerm_lb.lab.id]
  description         = "This alert will monitor the load balancer, when it degrades or is unavailable it fires."
  tags                = merge(local.common_tags, { role = "alerts" })

  criteria {
    category = "ResourceHealth"

    resource_health {
      current = ["Degraded", "Unavailable"]
    }
  }

  action {
    action_group_id = azurerm_monitor_action_group.lab.id
  }
}
