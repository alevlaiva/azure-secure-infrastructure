resource "azurerm_consumption_budget_resource_group" "rg_lab_dev" {
  name              = "budget-rg-lab-dev"
  resource_group_id = data.azurerm_resource_group.lab.id
  amount            = 55
  time_grain        = "Monthly"

  time_period {
    start_date = "2026-12-01T00:00:00Z"
  }

  notification {
    enabled        = true
    threshold      = 80.0
    operator       = "GreaterThanOrEqualTo"
    threshold_type = "Actual"

    contact_groups = [
      azurerm_monitor_action_group.lab.id
    ]
  }

  notification {
    enabled        = true
    threshold      = 100.0
    operator       = "GreaterThanOrEqualTo"
    threshold_type = "Actual"

    contact_groups = [
      azurerm_monitor_action_group.lab.id
    ]
  }

  notification {
    enabled        = true
    threshold      = 100.0
    operator       = "GreaterThanOrEqualTo"
    threshold_type = "Forecasted"

    contact_groups = [
      azurerm_monitor_action_group.lab.id
    ]
  }
}
