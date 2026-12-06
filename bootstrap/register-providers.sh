#!/usr/bin/env bash
# Registers the Azure resource providers this project uses.
# infra/ sets resource_provider_registrations = "none", so Terraform never registers them itself.
# Run once per subscription with an account that has rights at subscription scope (e.g. Owner).
# Safe to re-run: registering a provider that is already registered changes nothing.
set -euo pipefail

providers=(
  Microsoft.Compute              # VMs, disks
  Microsoft.Network              # VNet, NSG, load balancer, public IP, Bastion
  Microsoft.Storage              # Terraform state storage account
  Microsoft.KeyVault             # Key Vault, TLS certificate
  Microsoft.ManagedIdentity      # id-pipeline, id-web, federated credential
  Microsoft.OperationalInsights  # Log Analytics workspace
  Microsoft.Insights             # Azure Monitor: DCR, alerts, action group
  Microsoft.Logic                # Logic App (Slack notifications)
  Microsoft.Maintenance          # Update Manager maintenance configuration
  Microsoft.PolicyInsights       # Azure Policy compliance
  Microsoft.Consumption          # Budget
)

for ns in "${providers[@]}"; do
  echo "Registering $ns..."
  az provider register --namespace "$ns" --wait
done

echo "Done. Check with:"
echo "  az provider list --query \"[?registrationState=='Registered'].namespace\" -o tsv | sort"
