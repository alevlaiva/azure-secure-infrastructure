# bootstrap/

This module exists to solve the chicken-and-egg problem, and it's one of the possible solutions. It creates what the `infra/` module needs to work: the storage where Terraform keeps its remote state (without it, `terraform init` in the pipeline fails because the backend doesn't exist), and the roles and OIDC trust the pipeline needs to sign in and deploy. The pipeline can't create these for itself, so this module is applied locally from my Mac.

## What it creates

| Resource | Name | Why |
|---|---|---|
| Resource group | `rg-tfstate` | Holds the state storage and the pipeline identity, kept apart from the lab so its teardown can't touch them |
| Resource group | `rg-lab-dev` | Where the pipeline deploys. Created here because the pipeline has no rights at subscription scope |
| Storage account | `stlabtfstate050201` | Remote state for `infra/`. Entra ID only (shared keys off), versioning + 7-day soft delete |
| Blob container | `tfstate` | Private container for the state file. The only place the pipeline can read and write blobs |
| Managed identity | `id-pipeline` | The identity the pipeline signs in as (OIDC). Lives in `rg-tfstate` so the pipeline can't modify it |
| Managed identity | `id-web` | The VMs' identity. The Key Vault extension uses it to fetch the TLS certificate |
| Role assignment | Contributor | `id-pipeline` on `rg-lab-dev`: deploy the lab. Can't grant roles |
| Role assignment | Storage Blob Data Contributor | `id-pipeline` on the `tfstate` container: read and write state |
| Role assignment | Key Vault Secrets User | `id-web` on `rg-lab-dev`: read the TLS certificate from Key Vault |
| Role assignment | Key Vault Certificates Officer | `id-pipeline` on `rg-lab-dev`: create the TLS certificate in Key Vault |
| Federated credential | `fic-sc-azure-lab-dev` | On `id-pipeline`: trusts only tokens for the `sc-azure-lab-dev` service connection. No stored secrets |
| Management lock | `lock-rg-tfstate` | `CanNotDelete` on `rg-tfstate`: protects the state and the pipeline identity from deletion. Doesn't protect blob data |

## Why it's applied locally, not by the pipeline

It's applied locally, from my Mac, to create the environment `infra/` needs to work. It can't run in the pipeline because:

1. The state storage doesn't exist yet, so the bootstrap keeps its own state locally.
2. Creating the resource groups needs rights at subscription scope, and granting roles needs a role like Owner, so I apply it with my own account (`az login`).
3. If the pipeline had those rights, it could grant roles to itself (privilege escalation). That's why it only gets the roles it needs on `rg-lab-dev` and the state container, and none that can grant roles.

## Prerequisites

- An Azure subscription where you have **Owner** (needed to create identities and grant roles)
- Azure CLI, signed in with `az login`
- Terraform 1.11 or later (tested with 1.17.2)
- An Azure DevOps organization and project
- The azurerm provider version is pinned by `.terraform.lock.hcl`, so `terraform init` installs the same one

## Step 0: register resource providers

`infra/` sets `resource_provider_registrations = "none"`: registering providers needs rights at subscription scope, and the pipeline identity has none by design. So I register them once with my own account, using the script below.

From `bootstrap/`:

```bash
./register-providers.sh
```

It registers 11 providers (Compute, Network, Storage, KeyVault, ManagedIdentity, OperationalInsights, Insights, Logic, Maintenance, PolicyInsights, Consumption). Each line in the script says what uses it. Re-running it is safe.

## Steps

### 1. Apply 1: foundations

The first apply created `rg-tfstate`, with the storage account and `tfstate` container that hold the remote state, plus `rg-lab-dev`, the `id-pipeline` identity and its role assignments: Contributor on `rg-lab-dev` and Storage Blob Data Contributor on the container. `id-web` and the two Key Vault roles were added later in the same step.

The federated credential had to wait. Its values come from the service connection, and the service connection needs `id-pipeline`'s client ID, which only exists after this step.

### 2. Service connection draft (manual)

In Azure DevOps I created the service connection `sc-azure-lab-dev`: type "App registration or managed identity (manual)" with workload identity federation. It needed the tenant ID, the subscription ID and name, and `id-pipeline`'s client ID from step 1. Scope level is Subscription, but that grants nothing; the role assignments decide what the pipeline can do. "Grant access permission to all pipelines" is off, so each pipeline has to be authorized.

Azure DevOps then generated the issuer (Entra ID) and the subject identifier (the service connection). I declared two variables for them in `variables.tf` (`federation_issuer` and `federation_subject`) and put the values in `terraform.tfvars`, which is gitignored; `terraform.tfvars.example` shows the format with placeholders. Then I saved the connection as a draft: it can't be verified until the federated credential exists.

### 3. Apply 2: federated credential

The second apply created the federated credential `fic-sc-azure-lab-dev` on `id-pipeline`. It's the trust rule Entra ID checks before letting the pipeline sign in as `id-pipeline`. All three values must match:

- **Issuer:** who signed the token (Entra ID, for my tenant)
- **Subject:** whose token it is (the `sc-azure-lab-dev` service connection)
- **Audience:** `api://AzureADTokenExchange`, the fixed value for workload identity federation

No secret is stored anywhere: Azure DevOps gets a short-lived token for each run, and Entra ID exchanges it for an access token for `id-pipeline`.

### 4. Verify the service connection (manual)

Back in Azure DevOps, on the draft: **Finish setup**, then **Verify and save**. It answered "Service connection configuration completed", which proves the whole sign-in chain works: Azure DevOps got a token, Entra ID matched it against the federated credential, and the pipeline can now sign in as `id-pipeline` without any stored secret.

This only tests authentication. Authorization (what the roles allow) is tested by the first pipeline run.

### 5. Lock `rg-tfstate`

A last apply added a `CanNotDelete` lock on `rg-tfstate`. It protects the remote state (storage account and container) and `id-pipeline` from being deleted, whatever role someone has. To delete them, the lock has to be removed first, which also needs a role like Owner.

It's one of two layers. `prevent_destroy` on the storage account and container stops Terraform before it sends anything to Azure; the lock stops the delete in Azure itself.

What it doesn't protect: the state file's contents. A lock only blocks management operations, so the blob can still be overwritten or deleted through the data plane. Blob versioning (to roll back an overwrite) and 7-day soft delete (to undo a delete) cover that.

## Outputs

Eight outputs, grouped by who uses them. They're IDs, not secrets, but I keep the real values out of this repo.

| Used by | Outputs |
|---|---|
| Azure DevOps service connection | `pipeline_client_id`, `tenant_id`, `subscription_id` |
| `infra/` backend (remote state) | `tfstate_rg_name`, `storage_account_name`, `container_name` |
| The VMs in `infra/` | `id_web_id` (attaches the identity to the VMs), `id_web_client_id` (tells the Key Vault extension which identity to use) |

## Trade-offs

| Decision | What I give up | Why I accept it |
|---|---|---|
| Storage account with `public_network_access = "Enabled"` | The state storage is reachable from the internet at network level. Getting in still needs Entra ID and an RBAC role, because shared keys are off | Microsoft-hosted Azure DevOps agents don't run inside my VNet, so they can't reach a private endpoint. An agent that does (self-hosted, or a Managed DevOps Pool injected into a VNet) would let me use a private endpoint and turn public access off |
| Key Vault roles scoped to `rg-lab-dev`, not to the vault | Wider than needed: `id-web` could read secrets, and `id-pipeline` manage certificates, in any vault in that resource group | The vault doesn't exist yet when the bootstrap runs, and there's only one vault in the lab |
| Bootstrap state kept locally on my Mac | If the file is lost, Azure keeps running but Terraform no longer knows it manages these resources; I'd have to recover them with `terraform import`. It also holds secrets (the storage account keys) | The bootstrap is applied rarely, by one person. FileVault encrypts the disk. In a team I'd move it to a storage account the pipeline has no role on (see ADR-002) |
