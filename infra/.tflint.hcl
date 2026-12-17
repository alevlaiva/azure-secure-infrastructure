# TFLint configuration for infra/.
# The bundled Terraform ruleset stays on its default "recommended" preset.
# The azurerm ruleset adds Azure-specific checks (e.g. invalid VM sizes).
# Installed by `tflint --init`; the release is verified.
plugin "azurerm" {
  enabled = true
  version = "0.33.0"
  source  = "github.com/terraform-linters/tflint-ruleset-azurerm"
}
