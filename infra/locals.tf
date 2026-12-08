locals {
  # tflint-ignore: terraform_unused_declarations
  common_tags = {
    "workload"    = "azure-secure-infra"
    "environment" = "dev"
    "owner"       = "alexander-vladimirov"
    "managed-by"  = "terraform"
    "expires-on"  = "2026-12-24"
  }
}
