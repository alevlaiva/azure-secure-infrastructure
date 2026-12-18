# Architecture Decision Records

[Español](../ADR_es/README.md)

These are the big decisions of this project. For each one I explain what I needed, what options I had, what I chose and what I give up with it. The READMEs only summarize them.

| ADR | Title | Status | Date |
|-----|-------|--------|------|
| [001](ADR-001.md) | Authenticate the pipeline with OIDC as a user-assigned managed identity | Accepted | 2026-12-02 |
| [002](ADR-002.md) | Keep the bootstrap/ state local | Accepted | 2026-12-04 |
| [003](ADR-003.md) | Keep public network access on the state storage account, protected by Entra ID only | Accepted | 2026-12-05 |
| [004](ADR-004.md) | Grant all roles from bootstrap/, none from the pipeline | Accepted | 2026-12-06 |
| [005](ADR-005.md) | Keep public network access on the Key Vault, protected by Entra ID only | Accepted | 2026-12-10 |
| [006](ADR-006.md) | Sign in to the VMs with Entra ID through Bastion Basic | Accepted | 2026-12-10 |
