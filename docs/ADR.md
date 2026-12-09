# Architecture Decision Records

The decisions behind this project, with the context and trade-offs that the READMEs only summarise.

| ADR | Title | Status | Date |
|-----|-------|--------|------|
| [001](#adr-001--authenticate-the-pipeline-with-oidc-as-a-user-assigned-managed-identity) | Authenticate the pipeline with OIDC as a user-assigned managed identity | Accepted | 2026-12-02 |
| [002](#adr-002--keep-the-bootstrap-state-local) | Keep the bootstrap/ state local | Accepted | 2026-12-04 |
| [003](#adr-003--keep-public-network-access-on-the-state-storage-account-protected-by-entra-id-only) | Keep public network access on the state storage account, protected by Entra ID only | Accepted | 2026-12-05 |
| [004](#adr-004--grant-all-roles-from-bootstrap-the-pipeline-assigns-none) | Grant all roles from bootstrap/; the pipeline assigns none | Accepted | 2026-12-06 |

---

## ADR-001 — Authenticate the pipeline with OIDC as a user-assigned managed identity

- **Status:** Accepted
- **Date:** 2026-12-02

### Context
The Terraform pipeline runs in Azure DevOps, on Microsoft-hosted agents: Microsoft VMs outside my subscription, fresh for every job. Nothing of mine can be attached to them, so the pipeline has to prove who it is with a federated token instead. To deploy anything with Terraform it needs an identity in Azure with roles, plus what `bootstrap/` prepares beforehand: the federated credential, the state storage and the role assignments.

My requirements for that identity:
- no long-lived secret anywhere
- least privilege
- the pipeline must not be able to change its own identity or its roles, otherwise it could escalate its own privileges

How workload identity federation (OIDC) works here:
- **ID card:** Azure DevOps asks Microsoft Entra ID for a short-lived ID token for the service connection `sc-azure-lab-dev`. Entra ID is the **issuer**: it signs the card, and the **subject** written on it is the service connection.
- **Bouncer:** Entra ID checks the card against the **guest list**, the federated credential on the identity (issuer + subject + audience). If they match, it hands out an access token for that identity. A mismatch fails here with an `AADSTS…` error (authentication).
- **Doors:** Azure RBAC then checks the identity's role assignments on every Azure call. No matching role means 403 (authorization).

New service connections use the Entra issuer; the older Azure DevOps issuer (`vstoken.dev.azure.com`) retires on 1 July 2027 ([Learn](https://learn.microsoft.com/azure/devops/pipelines/release/configure-workload-identity)).

### Options considered
1. **App registration + client secret:** the classic approach, but the secret is long-lived (up to 24 months): it can leak from Azure DevOps or a log, and someone has to rotate it before it expires or the pipeline stops.
2. **App registration + workload identity federation:** no secret, but it's an Entra object outside any resource group: created and cleaned up by hand (orphaned registrations), and whether I can create one depends on an Entra tenant setting, not on my Azure roles.
3. **User-assigned managed identity + workload identity federation:** no secret, and it's an Azure resource: `bootstrap/` creates, tags and deletes it like any other resource, using only Azure RBAC. A system-assigned identity isn't an option: it's tied to one Azure resource of mine and dies with it, the agent isn't mine, and federated credentials are only supported on user-assigned identities ([Learn](https://learn.microsoft.com/entra/workload-id/workload-identity-federation-create-trust-user-assigned-managed-identity)).

### Decision
We will use option 3: the user-assigned managed identity `id-pipeline` in `rg-tfstate`, federated with the service connection `sc-azure-lab-dev` ("App registration or Managed identity (manual)" + workload identity federation, Microsoft Entra issuer). `bootstrap/` creates the identity, its federated credential and its roles; the pipeline only uses it.

Why over long-lived secrets: security. A client secret can leak from Azure DevOps or a pipeline log and has to be rotated before it expires; a federated credential stores no secret, and the tokens it relies on are short-lived. It is also the enterprise pattern: Microsoft made workload identity federation the recommended scheme for new Azure service connections ([release notes](https://learn.microsoft.com/azure/devops/release-notes/2023/sprint-227-update)), and its Azure Landing Zones bootstrap module recommends OIDC federation for the `azurerm` provider ([AVM module](https://github.com/Azure/terraform-azure-avm-ptn-alz-application-landing-zone-cicd-bootstrap-azure-devops)).

The identity lives in `rg-tfstate`, not `rg-lab-dev`: the pipeline is Contributor on `rg-lab-dev`, so an identity there could be deleted by the pipeline or given an extra federated credential, letting another pipeline or repo sign in as it. It must also outlive `rg-lab-dev`, which is torn down. Access to state does not depend on where the identity lives; it comes from the role assignment on the `tfstate` container.

### Consequences
- **Positive:** no secret in the repo, in Azure DevOps or on the agent; tokens are short-lived. Authentication (Entra ID) and authorization (Azure RBAC) stay visibly separate: a wrong federated credential fails with an `AADSTS…` error, a missing role with 403.
- **Negative:** chicken-and-egg: the pipeline can't create the identity it signs in with, so I run `bootstrap/` locally from my Mac with Owner rights, then set up the service connection in the Azure DevOps portal by hand, in a fixed order (create the identity → service connection draft → federated credential → verify). Issuer and subject must match exactly. The subject is the service connection, not the pipeline, so every pipeline authorized on `sc-azure-lab-dev` signs in as `id-pipeline`.
- **Follow-up:** keep "Grant access permission to all pipelines" off and authorize pipelines one by one. Future improvements: separate plan and apply identities, and Branch control / Required template checks on the service connection.

---

## ADR-002 — Keep the bootstrap/ state local

- **Status:** Accepted
- **Date:** 2026-12-04

### Context
`bootstrap/` creates the backbone the pipeline needs: the state storage account and container, the two managed identities, the federated credential and the role assignments. On its first apply none of that exists, so its state can't live in the storage account it is about to create. I apply it from my Mac.

The local `bootstrap/terraform.tfstate` holds secrets. Terraform runs as me and reads the storage account through the management plane (ARM), which still returns both account keys, so the state holds them and four connection strings in plain text (verified 5 Dec by checking lengths with `jq`, never printing values). `shared_access_key_enabled = false` only blocks using those keys on the data plane; anyone who could turn shared keys back on (Contributor or Owner on the account) can list the keys anyway.

### Options considered
1. **Local state on my Mac:** no chicken-and-egg, and the file never sits where the pipeline or the internet can reach it.
2. **Start local, then migrate to the same storage account** (`terraform init -migrate-state`): `id-pipeline` is Storage Blob Data Contributor on the `tfstate` container, so if the bootstrap state ended up there (or the role were widened), the pipeline could read the account keys and overwrite or delete the bootstrap state. It is also circular: `bootstrap/` would manage the storage account that holds its own state, so a teardown or a recreate deletes the state it is using.
3. **A separate storage account created by hand, just for the bootstrap state:** it is not in code, so its configuration can't be reviewed or rebuilt the same way and can drift. It only moves the chicken-and-egg one step back.

### Decision
We will use option 1: `bootstrap/` has no backend block, and its state stays in `bootstrap/terraform.tfstate` on my Mac, gitignored and protected by FileVault.

### Consequences
- **Positive:** no extra infrastructure, and the most sensitive state in the project is out of reach of the pipeline and the network.
- **Negative:** a single copy: if the file is lost, Terraform loses track of the bootstrap resources and I'd have to bring them back with `terraform import`. Only I can run `bootstrap/`, with no sharing. The file holds the account keys in plain text: once, `terraform plan -out=main.tf` overwrote a tracked file with a plan (which contains the state), and I caught it before `git add`. Since then plan files are named `*.tfplan` and gitignored, and I run `git status` before every `git add`.
- **Follow-up:** regenerate both account keys if the file ever leaks, or before shared keys are turned back on. Add a secret scanner as a pre-commit hook. In a team, keep the bootstrap state remote, in a storage account that the pipeline has no role on.

---

## ADR-003 — Keep public network access on the state storage account, protected by Entra ID only

- **Status:** Accepted
- **Date:** 2026-12-05

### Context
The `infra/` state (`dev_lab.tfstate`) lives in a blob container in `rg-tfstate`. Terraform state stores every attribute of every resource in plain text, including secrets: once Log Analytics is deployed, its shared keys will be in it. `sensitive = true` only hides them in the CLI output. Encryption at rest doesn't help here: Azure decrypts the blob for anyone allowed to read it. Whoever can read the state gets working keys to my resources.

One client needs the state: the pipeline, from Microsoft-hosted agents outside my network. I never run `infra/` from my Mac.

What protects the blob whatever the network setting:
- **Entra ID + RBAC:** every request needs a token, and only `id-pipeline` has a data role on the container; any other identity gets 403, including my own account: it's Owner of the subscription, a management role with no data access. It could grant itself a data role, but that shows up in the Activity log.
- **Shared keys off** (`shared_access_key_enabled = false`): the account keys and any SAS signed with them don't work, so nothing can skip Entra ID.
- **Private container**, no anonymous access.

### Options considered
1. **Public network access on, protected by Entra ID + RBAC only:** works from Microsoft-hosted agents with no network setup.
2. **Private endpoint + public access off:** Microsoft-hosted agents can't reach a private endpoint, so I'd need agents inside my VNet ([Managed DevOps Pools or scale set agents](https://learn.microsoft.com/azure/devops/organizations/security/allow-list-ip-url?view=azure-devops#ip-addresses-and-range-restrictions)). That's extra cost (agents, private endpoint, private DNS zone). With scale set or self-hosted agents I'd also maintain the VMs, and they'd need vCPUs from my 4-vCPU quota, which is reserved for the two web VMs.

### Decision
We will use option 1: `public_network_access = "Enabled"`, with Entra ID + RBAC as the only way in. Shared keys stay off and the container stays private, so identity is the barrier, not the network.

### Consequences
- **Positive:** the pipeline works from Microsoft-hosted agents with no network setup. Every access is tied to an identity and a role.
- **Negative:** the storage account is reachable from the internet at network level. Security depends entirely on Entra ID + RBAC: a stolen token for `id-pipeline` would work from anywhere until it expires; a stolen token for my account can't read the blob directly, but as Owner it could grant itself access.
- **Follow-up:** with agents inside a VNet (a Managed DevOps Pool with VNet injection, or self-hosted), add a private endpoint and turn public access off.

---

## ADR-004 — Grant all roles from bootstrap/; the pipeline assigns none

- **Status:** Accepted
- **Date:** 2026-12-06

### Context
The pipeline (`id-pipeline`) is Contributor on `rg-lab-dev`. Contributor manages resources (control plane), but it can't read what's inside a Key Vault (data plane) and it [can't create role assignments](https://learn.microsoft.com/azure/role-based-access-control/built-in-roles/privileged#contributor). The first part only holds with the RBAC permission model: with the legacy access policy model, Contributor [can grant itself data access](https://learn.microsoft.com/azure/key-vault/general/rbac-access-policy). So the vault must use RBAC, and switching it back to access policies [needs `roleAssignments/write`](https://learn.microsoft.com/azure/key-vault/general/rbac-guide), which Contributor doesn't have.

The web tier needs two Key Vault data roles:
- `id-pipeline`: Key Vault Certificates Officer, to create the TLS certificate in the vault;
- `id-web` (attached to the VMs): Key Vault Secrets User, so the VMs can read that certificate.

Creating these role assignments from `infra/` would mean giving the pipeline a role that can assign roles. A compromised run could then make itself Owner of `rg-lab-dev` or give access to any other identity, and it would look like a normal deployment.

### Options considered
1. **Role Based Access Control Administrator with a condition** (drafted, never applied): Microsoft's [constrained delegation](https://learn.microsoft.com/azure/role-based-access-control/delegate-role-assignments-overview), limited to the two Key Vault roles, service principals only, never itself. It's still a role that can grant access, and the condition I write myself is the only barrier: one wrong role ID, or a new role it doesn't cover, and the limit is gone.
2. **Key Vault Data Access Administrator:** has a [built-in condition](https://learn.microsoft.com/azure/role-based-access-control/delegate-role-assignments-overview#built-in-roles-with-conditions) that only allows Key Vault roles. That list includes Key Vault Administrator, so a compromised pipeline could give it to itself and read every secret and certificate in `rg-lab-dev`.
3. **The pipeline assigns no roles:** I grant both Key Vault roles in advance from `bootstrap/`, which I apply from my Mac.

### Decision
We will use option 3: the pipeline gets no role that can assign roles. `bootstrap/` grants Key Vault Certificates Officer to `id-pipeline` and Key Vault Secrets User to `id-web`, both on `rg-lab-dev`, because the vault doesn't exist yet when `bootstrap/` runs. Only I can grant roles, so the pipeline can never escalate its own access.

### Consequences
- **Positive:** the pipeline can't grant access to itself or anyone else. Every role assignment lives in `bootstrap/`, so the full list is in one place.
- **Negative:** the roles are scoped to `rg-lab-dev`, not the vault, so both identities reach every vault in the group (acceptable with one vault). Any new role means changing `bootstrap/` and applying it locally, outside the pipeline.
- **Follow-up:** scope the roles to the vault itself, with a separate root module and state that runs after the vault exists (a future improvement; overkill for this lab).
