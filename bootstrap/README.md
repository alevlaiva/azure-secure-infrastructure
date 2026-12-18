# bootstrap/

[Español](README_es.md)

This module solves the chicken and egg problem: the pipeline needs an identity, roles and a place to keep its state before it can deploy anything, and it can't create them for itself. So I create them here, and I apply this module from my Mac.

## What it creates

| Resource | Name | Why |
|---|---|---|
| Resource group | `rg-tfstate` | Holds the state storage and the pipeline identity, apart from `rg-lab-dev` so a teardown can't touch them |
| Resource group | `rg-lab-dev` | Where the pipeline deploys. It's created here because the pipeline has no rights on the subscription |
| Storage account | `stlabtfstate050201` | Keeps the state of `infra/`. Entra ID only (shared keys off), with versioning and 7-day soft delete |
| Blob container | `tfstate` | Private container for the state file. The only place where the pipeline can read and write blobs |
| Managed identity | `id-pipeline` | The pipeline signs in as this identity (OIDC). It lives in `rg-tfstate` so the pipeline can't change it |
| Managed identity | `id-web` | The VMs use it to download the TLS certificate from Key Vault |
| Managed identity | `id-logic` | The Logic App uses it to read the Slack webhook from Key Vault |
| Federated credential | `fic-sc-azure-lab-dev` | Makes `id-pipeline` trust only the `sc-azure-lab-dev` service connection |
| SSH public key | `lab-dev-key` | The public half of my breakglass key. `infra/` reads it to create the VMs |
| Management lock | `lock-rg-tfstate` | Stops anyone from deleting `rg-tfstate` and its resources |

These are all the roles of the project. The pipeline can't grant any ([ADR-004](../docs/ADR_en/ADR-004.md)).

| Who | Role | Where |
|---|---|---|
| `id-pipeline` | Contributor | `rg-lab-dev` |
| `id-pipeline` | Storage Blob Data Contributor | the `tfstate` container |
| `id-pipeline` | Key Vault Certificates Officer | `rg-lab-dev` |
| `id-web` | Key Vault Secrets User | `rg-lab-dev` |
| `id-logic` | Key Vault Secrets User | `rg-lab-dev` |
| My account | Virtual Machine Administrator Login | `rg-lab-dev` |

## Why I apply it from my Mac

- **The state storage doesn't exist yet:** the first time I apply it there's nowhere to keep its state, so it stays local ([ADR-002](../docs/ADR_en/ADR-002.md)).
- **It needs a lot of permissions:** creating resource groups needs rights on the subscription, and granting roles needs a role like Owner. My account has them.
- **The pipeline shouldn't have them:** with those rights it could grant roles to itself.

## The order I had to follow

There's a second chicken and egg problem inside this module. The federated credential needs two values, the issuer and the subject, and Azure DevOps only generates them when I create the service connection. But the service connection needs the client ID of `id-pipeline`, which doesn't exist until Terraform creates it. I solved it in four steps:

1. **First apply:** it created the resource groups, the state storage, and `id-pipeline` with its roles.
2. **Service connection as a draft:** I created it by hand in Azure DevOps with that client ID, and Azure DevOps gave me the issuer and the subject.
3. **Second apply:** it created the federated credential with those two values.
4. **Verify:** Azure DevOps got a token and Entra ID accepted it. This only proves that the sign-in works. The roles were tested by the first pipeline run.

The issuer and the subject contain my tenant and organization IDs, so they're in `terraform.tfvars`, which is gitignored.

## How the state is protected

If the state of `infra/` is lost, Terraform forgets what it deployed. Each layer protects against something different:

- **`prevent_destroy`:** Terraform refuses to delete the storage account and the container.
- **The lock:** Azure refuses to delete the storage account too, even if someone tries it from the portal. An Owner would have to remove the lock first.
- **Versioning and soft delete:** the lock doesn't protect what's inside the account. If the state is overwritten I can go back to an older version, and if the file or the container is deleted I can recover it for 7 days.

## Resource providers

Azure needs each service to be registered in the subscription before you can use it. Terraform usually does it, but that needs rights on the subscription and the pipeline has none. So I turned it off in `infra/` and registered the 11 providers with my own account, using the `register-providers.sh` script.

## Trade-offs

What I give up with these decisions is in [ADR-002](../docs/ADR_en/ADR-002.md) (local state), [ADR-003](../docs/ADR_en/ADR-003.md) (state storage open to the internet) and [ADR-004](../docs/ADR_en/ADR-004.md) (roles on the resource group).
