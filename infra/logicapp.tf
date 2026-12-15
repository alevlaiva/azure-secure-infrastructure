data "azurerm_user_assigned_identity" "logicapp" {
  name                = "id-logic"
  resource_group_name = data.azurerm_resource_group.lab.name
}

resource "azurerm_logic_app_workflow" "slack" {
  name                = "logic-slack-alerts-lab-dev"
  resource_group_name = data.azurerm_resource_group.lab.name
  location            = data.azurerm_resource_group.lab.location
  tags                = merge(local.common_tags, { role = "workflow-logic-app-slack" })

  identity {
    type         = "UserAssigned"
    identity_ids = [data.azurerm_user_assigned_identity.logicapp.id]
  }
}

resource "azurerm_logic_app_trigger_http_request" "slack" {
  logic_app_id = azurerm_logic_app_workflow.slack.id
  name         = "logic-app-trigger-dev-lab"
  schema       = jsonencode({})
  method       = "POST"
}

# Step 1 of the workflow: read the Slack webhook URL from Key Vault as id-logic.
resource "azurerm_logic_app_action_custom" "get_secret" {
  name         = "Get_secret"
  logic_app_id = azurerm_logic_app_workflow.slack.id

  body = jsonencode({
    type = "Http"
    inputs = {
      method = "GET"
      uri    = "${azurerm_key_vault.lab.vault_uri}secrets/slack-webhook-url?api-version=2025-07-01"
      authentication = {
        type     = "ManagedServiceIdentity"
        identity = data.azurerm_user_assigned_identity.logicapp.id
        audience = "https://vault.azure.net"
      }
    }
    runAfter = {}
    runtimeConfiguration = {
      secureData = {
        properties = ["outputs"]
      }
    }
  })
}

# Step 2 of the workflow: post the alert to Slack using the URL read in step 1.
resource "azurerm_logic_app_action_custom" "post_slack" {
  name         = "Post_to_Slack"
  logic_app_id = azurerm_logic_app_workflow.slack.id

  body = jsonencode({
    type = "Http"
    inputs = {
      method = "POST"
      uri    = "@body('Get_secret')?['value']"
      headers = {
        "Content-Type" = "application/json"
      }
      body = {
        text = "Azure alert @{triggerBody()?['data']?['essentials']?['monitorCondition']}: @{triggerBody()?['data']?['essentials']?['alertRule']} (@{triggerBody()?['data']?['essentials']?['severity']})"
      }
    }
    runAfter = {
      Get_secret = ["Succeeded"]
    }
    runtimeConfiguration = {
      secureData = {
        properties = ["inputs"]
      }
    }
  })

  depends_on = [azurerm_logic_app_action_custom.get_secret]
}
