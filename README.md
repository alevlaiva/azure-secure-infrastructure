# Azure Secure Infrastructure

[Español](README_es.md)

Azure infrastructure deployed with Terraform through an Azure DevOps pipeline. The pipeline authenticates to Azure with workload identity federation (OIDC) and the workloads use managed identities. The pipeline deploys `infra/`: two web VMs in separate availability zones behind a zone-redundant Load Balancer, TLS certificates from Key Vault, admin access only through Azure Bastion, and Azure Monitor alerting. I built the project to practise enterprise patterns: principle of least privilege, no credentials in the code or the pipeline, and observability.

**Tech stack:** Azure (VMs, Load Balancer, Bastion, Key Vault, Monitor, Logic Apps) · Terraform · Azure DevOps (Repos, Pipelines) · Microsoft Entra ID · Checkov · TFLint

[![Architecture](docs/images/architecture-v2.png)](docs/images/architecture-v2.svg)

## Highlights

- **No stored secrets:** the pipeline signs in to Azure with a short-lived token (OIDC), so there's no password or key to leak or rotate.
- **The pipeline can't grant roles:** only I can, from `bootstrap/`.
- **Automatic certificate renewal:** Key Vault is configured to renew the TLS certificate automatically, and the VMs are configured to pick up the new one without a redeploy.
- **No public SSH:** the VMs have no public IP, admin access goes only through Azure Bastion, with Microsoft Entra ID sign-in and a breakglass SSH key as a fallback.
- **Two availability zones:** two VMs in different zones behind a zone-redundant Load Balancer, patched on different days so one can keep serving while the other updates.

## Repository structure

```
.
├── bootstrap/                  # Applied locally (ADR-002): state, resource groups, identities, RBAC
│   ├── main.tf
│   ├── register-providers.sh   # Registers the resource providers infra/ needs
│   └── README.md               # What it creates and why I apply it locally
├── infra/                      # Deployed only by the pipeline
│   ├── networking.tf           # VNet, app subnet, NSG rules
│   ├── bastion.tf              # Azure Bastion and its NSG
│   ├── loadbalancer.tf         # Standard Load Balancer, health probe, outbound rule
│   ├── compute.tf              # Web VMs (zones 1 and 3) and their extensions
│   ├── cloud-init/web.yaml     # nginx with the TLS certificate from Key Vault
│   ├── keyvault.tf             # Key Vault (RBAC) and TLS certificate
│   ├── monitoring.tf           # Log Analytics, AMA + DCR, alerts, action group
│   ├── logicapp.tf             # Logic App that posts alerts to Slack
│   ├── maintenance.tf          # Staggered guest patching schedules (Update Manager)
│   └── budget.tf               # Resource group budget alerts
├── pipelines/
│   ├── azure-pipelines.yml     # Validate → Plan → Apply (manual approval)
│   └── templates/              # Terraform install, TFLint, Checkov, az CLI login via OIDC
└── docs/
    ├── ADR_en/ · ADR_es/       # Architecture decision records (EN / ES)
    ├── architecture-v2.drawio
    └── images/                 # Diagram and evidence screenshots
```

## Bootstrap

Before designing and implementing the pipeline I had to create the backbone for it to work (chicken and egg problem), that's why `bootstrap/` exists. It creates the storage account where the tfstate of `infra/` lives, the managed identities `id-pipeline`, `id-web`, `id-logic`, the federated credential and the role assignments for the three identities and my own account.
For a more detailed explanation, see the [bootstrap README](bootstrap/README.md). For the decisions behind it, see [ADR-001](docs/ADR_en/ADR-001.md) (pipeline identity), [ADR-002](docs/ADR_en/ADR-002.md) (local state) and [ADR-004](docs/ADR_en/ADR-004.md) (role assignments).

## Pipeline

The pipeline runs on every push to `main` that changes `infra/**` or `pipelines/**`. It has three stages: Validate → Plan → Apply.

| Stage | What it does | Why |
|---|---|---|
| Validate | `terraform fmt`, `init` + `validate`, TFLint and Checkov | Catches formatting, syntax, best-practice and security issues before anything touches Azure. |
| Plan | Authenticates to Azure, reads the remote state, runs `terraform plan` and saves the plan as an artifact | Compares the code with the state and the real resources to find new changes and drift. If there are no changes, Apply is skipped |
| Apply | Waits for manual approval, then applies the saved plan. Only runs on `main` when Plan found changes | I review the plan output in the Plan logs before approving. Applying the saved file means what I approved is exactly what gets applied. If the state changed in between, Terraform rejects the plan as stale |

The Validate stage runs two scanners that check different things:

- **TFLint** is a linter for Terraform code. It runs its built-in Terraform ruleset plus the [azurerm ruleset](https://github.com/terraform-linters/tflint-ruleset-azurerm) (v0.33.0), which adds Azure-specific checks. When I enabled it, it flagged that the Key Vault and its certificate had no `prevent_destroy`, so I had to add it.
- **Checkov** is a static security scanner. It checks the code against built-in policies for common misconfigurations, such as an NSG open to the whole internet or a resource with public network access. Three of its checks are skipped on purpose in `infra/keyvault.tf`, each pointing to [ADR-005](docs/ADR_en/ADR-005.md).

The manual approval is a check on the `lab-dev` environment in Azure DevOps, not in the YAML. Terraform, TFLint, the azurerm ruleset and Checkov are pinned to fixed versions.

![Pipeline waiting for manual approval](docs/images/02-pipeline-approval-pending.png)

## Identity & RBAC

Every part that needs to reach Azure uses a managed identity, with only the roles it needs. I grant all the roles from `bootstrap/` myself ([ADR-004](docs/ADR_en/ADR-004.md)).

| Identity | Who uses it | Role | Where |
|---|---|---|---|
| `id-pipeline` | The pipeline (authenticates with OIDC) | Contributor | `rg-lab-dev` |
| `id-pipeline` | The pipeline, to read and write the Terraform state | Storage Blob Data Contributor | the `tfstate` container |
| `id-pipeline` | The pipeline, to create the TLS certificate in Key Vault | Key Vault Certificates Officer | `rg-lab-dev` |
| `id-web` | Both VMs: to download the TLS certificate and to send logs and metrics to Log Analytics | Key Vault Secrets User | `rg-lab-dev` |
| `id-logic` | The Logic App, to read the Slack webhook URL | Key Vault Secrets User | `rg-lab-dev` |
| Each VM's own identity | The Microsoft Entra ID sign-in extension | none | — |
| My user account | Signing in to the VMs | Virtual Machine Administrator Login | `rg-lab-dev` |

The VMs use `id-web` instead of their own identity because a VM's own identity only exists once the pipeline has created the VM, and then the pipeline would have to give it a role, which it can't. `id-web` is created beforehand in `bootstrap/`, gets its role there, and the VMs just attach it. Each VM still has its own identity turned on, with no roles, because the Entra ID sign-in extension won't install without it.

### Virtual Machines Access

The VMs have no public IP and only accept SSH from Bastion. I connect from the Azure portal through Bastion and sign in with my Entra ID account. My role lets me use sudo, and I don't need an SSH key.

Azure won't create a Linux VM without a local admin account, so I gave `admin-alex` an SSH key instead of a password, and password login is off. That key is my breakglass: if Entra ID sign-in on the VMs ever breaks, I can still get in through Bastion with it. The private key only exists on my Mac.

## Compute

### The VMs

| Name | Zone | Size | Image | OS disk |
|---|---|---|---|---|
| `vm-web-01` | 1 | `Standard_B2ls_v2` | Ubuntu 24.04 LTS | StandardSSD_LRS |
| `vm-web-02` | 3 | `Standard_B2ls_v2` | Ubuntu 24.04 LTS | StandardSSD_LRS |

I used zones 1 and 3 because my subscription only allowed those zones in Spain Central.

### Load Balancer

A Standard Load Balancer with a zone-redundant public IP (zones 1, 2 and 3) sends HTTPS traffic on port 443 to both VMs, and an HTTPS health probe takes a VM out of rotation if it stops answering. Its outbound rule is explained in [Network & security](#network--security).

I tested it by stopping `vm-web-01`: `vm-web-02` answered all six requests.

![Site still working with vm-web-01 stopped](docs/images/04-lb-failover-web01-down.png)

### Web server

cloud-init installs nginx on each VM. nginx serves the site on port 443 with the self-signed TLS certificate from Key Vault.

The VMs are configured to pick up the new certificate on their own when Key Vault renews it. Every hour, the Key Vault extension checks for a new version and saves it to a folder on the VM. A small watcher (a systemd path unit) keeps an eye on that folder: when something changes, it first checks that the nginx configuration is still valid, and only then tells nginx to reload with the new certificate.

### Extensions

| Extension | What it's for |
|---|---|
| AADSSHLoginForLinux | Entra ID sign-in on the VM |
| KeyVaultForLinux | Syncs the TLS certificate from Key Vault |
| AzureMonitorLinuxAgent | Monitors the VM and sends its logs and metrics to Log Analytics |

Checkov, the security scanner in the [Pipeline](#pipeline), has a rule that flags any extension on a VM, because every extension is extra software running on the machine, and less software means less to attack. I skip that rule for the VMs on purpose: all three extensions are needed. Without them there would be no Entra ID sign-in, no certificate sync and no monitoring. The reason is written next to the skip in `compute.tf`.

## Network & security

### Network

| Name | Address range | Purpose |
|---|---|---|
| `vnet-lab` | 10.10.0.0/16 | Virtual network which has two subnets, it lives inside `rg-lab-dev` |
| `snet-app` | 10.10.1.0/24 | The subnet for the `vm-web-01` and `vm-web-02` |
| `AzureBastionSubnet` | 10.10.2.0/26 | Special subnet required for Bastion to be deployed, the mask must be /26 or larger |

### What's reachable from the internet

| Public IP | Attached to | Port | What it's for |
|---|---|---|---|
| `pip-lb-lab-dev` | Load Balancer | 443 | HTTPS traffic to the website on both VMs |
| `pip-bas-lab-dev` | Bastion | 443 | Required by Bastion's Basic SKU. I connect to it from the Azure portal, and Bastion opens the SSH session to the VMs' private IPs, so SSH on the VMs is never exposed |

### NSG rules

| NSG | Rule | From | To | Port | Why |
|---|---|---|---|---|---|
| `nsg-app` | Allow-HTTPS-Inbound | Internet | `snet-app` | 443 | Lets web traffic reach the VMs |
| `nsg-app` | Allow-SSH-From-Bastion | `AzureBastionSubnet` | `snet-app` | 22 | Required for Bastion to be able to access the VMs |
| `nsg-app` | Deny-SSH-From-Vnet | VirtualNetwork | `snet-app` | 22 | Azure has a default rule that allows all traffic inside the VNet. Without this deny, every VM could SSH to the other. |

`nsg-bastion` has the 8 rules that Microsoft requires on `AzureBastionSubnet` ([Configure NSG rules for Azure Bastion](https://learn.microsoft.com/azure/bastion/bastion-nsg)). They're defined once in a `locals` map and created by a single resource with `for_each`.

| Rule | Direction | From | To | Port | Why |
|---|---|---|---|---|---|
| AllowHttpsInbound | Inbound | Internet | * | 443 | My browser session to Bastion |
| AllowGatewayManagerInbound | Inbound | GatewayManager | * | 443 | Lets Azure manage the Bastion host |
| AllowBastionHostCommunication | Inbound | VirtualNetwork | VirtualNetwork | 8080, 5701 | Bastion's internal components talk to each other |
| AllowAzureLoadBalancerInbound | Inbound | AzureLoadBalancer | * | 443 | Health probes |
| AllowSshRdpOutbound | Outbound | * | VirtualNetwork | 22, 3389 | Bastion opens the SSH session to the VMs |
| AllowAzureCloudOutbound | Outbound | * | AzureCloud | 443 | Sends Bastion's diagnostics and metering logs to Azure |
| AllowBastionCommunication | Outbound | VirtualNetwork | VirtualNetwork | 8080, 5701 | Bastion's internal components talk to each other |
| AllowHttpOutbound | Outbound | * | Internet | 80 | Session and certificate validation |

### Outbound

The VMs have no public IP and both subnets have default outbound access turned off, so their only way to the internet is the Load Balancer's outbound rule, which uses its public IP. Microsoft recommends this kind of explicit outbound over Azure's automatic default ([Default outbound access in Azure](https://learn.microsoft.com/azure/virtual-network/ip-services/default-outbound-access)).

apt and patching, the Entra ID sign-in extension, the Key Vault certificate sync and the Azure Monitor agent all go out this way. The traffic isn't filtered by destination: `nsg-app` has no outbound rules, and filtering by domain would need Azure Firewall.

### Key Vault

| Item | How it got there | Who reads it | Renewal |
|---|---|---|---|
| `certificate-web` | Terraform resource, created by the pipeline | Both VMs (`id-web`) | Configured to renew automatically 30 days before it expires (valid for 12 months) |
| `slack-webhook-url` | Added by hand with a temporary role that I removed afterwards (manual just-in-time access) | The Logic App (`id-logic`) | None, changed by hand |

How the vault is protected:

- **Access through Azure roles only:** the vault uses the RBAC permission model, so nobody can directly read the certificate or the webhook without a Key Vault data role, not even an Owner or Contributor. Who has which role is in [Identity & RBAC](#identity--rbac). With the older access policy model, the pipeline as Contributor could have granted itself access ([ADR-004](docs/ADR_en/ADR-004.md)).
- **Nothing is lost by accident:** soft delete keeps a deleted vault, certificate or secret recoverable for 7 days, and purge protection stops anyone, Owner included, from deleting it for good before those 7 days are over.
- **Every access is logged:** the vault sends its audit logs (AuditEvent) to Log Analytics, so I can see who read or changed what, and when.
- **Public access is on:** the pipeline runs on Microsoft-hosted agents that can only reach public endpoints. Entra ID and RBAC decide who gets in ([ADR-005](docs/ADR_en/ADR-005.md)).

This is how a denied attempt to list the certificates looks in Log Analytics:

![Denied access to the Key Vault in the audit log](docs/images/09-keyvault-audit-403.png)

## Monitoring

Monitoring tells me if the site is working and who accessed what. If one VM goes down, the other one keeps serving the site: that's a degradation (Sev 2). If both go down, the site is completely down (Sev 0).

### What's collected

Everything goes to one Log Analytics workspace, `law-lab-dev`, and is kept for 30 days.

| Source | What it records | What it helps answer | Sent by |
|---|---|---|---|
| `vm-web-01` and `vm-web-02` | Sign-ins and sudo use | Who got in, and who used admin rights? | Azure Monitor Agent |
| `vm-web-01` and `vm-web-02` | System warnings and errors | What went wrong on the VM? | Azure Monitor Agent |
| `vm-web-01` and `vm-web-02` | CPU, memory, disk and load, every 60 seconds | Was the VM overloaded? | Azure Monitor Agent |
| Key Vault | Every access, plus its metrics | Who read or changed a secret? | Diagnostic setting |

### Alerts

| Alert | Fires when | What it means | Severity |
|---|---|---|---|
| `alert-lb-probe-lab-dev` | A VM answers less than 95% of its health checks over 5 minutes | That VM is down or failing, the other one keeps serving the site | Sev 2 |
| `alert-lb-datapath-lab-dev` | The Load Balancer can't deliver any traffic for 5 minutes | The site is completely down | Sev 0 |
| `alert-lb-health-lab-dev` | Azure reports the Load Balancer as degraded or unavailable | The Load Balancer has a problem, caused by Azure or by my own setup | None set |
| `alert-rbac-write-lab-dev` | A role assignment is created or changed in `rg-lab-dev` | Someone was given access. Permanent roles only come from `bootstrap/`, so I investigate anything I don't recognise | Sev 4 |

I tested the first two by stopping nginx, which looks the same to the Load Balancer as a VM going down: its health checks get no answer. I stopped it on one VM first and the Sev 2 alert fired. Then I stopped it on the other VM too: the Sev 2 alert fired again, followed by the Sev 0 alert. All of them went back to "Resolved" once nginx was running again. I also tested the role assignment alert: it fired on 15 December when I granted a role.

![Alerts fired](docs/images/11-alerts-fired.png)

![Alerts resolved](docs/images/13-alerts-resolved.png)

![Role assignment alert fired](docs/images/17-alert-rbac-fired.png)

### How an alert reaches me

Every alert is configured to go to my email and to a Slack channel at the same time, so if one fails I still have the other.

Email comes straight from Azure Monitor. Slack goes through a Logic App, which turns the alert into a short message. To post it, the Logic App reads the Slack webhook URL from Key Vault as `id-logic`. Anyone who has that URL can post in the channel, so I treat it as a secret.

![Slack alert](docs/images/16-slack-alert.png)

I can also see the alerts of the last 30 days in the Azure portal.

### What's not covered

The nginx logs aren't collected, and no alert uses the data from the VMs: it's there to investigate after something happens. Budget alerts are in [Operations](#operations).

## Operations

### Patching

The VMs are configured to update at night: `vm-web-01` on Saturday and `vm-web-02` on Sunday, both at 01:00 (Madrid time). I put them on different days so one can keep serving the site while the other one updates.

I only install critical and security updates, and a VM only restarts if the update needs it.

### Budget

I set a monthly budget on `rg-lab-dev` so I don't get a surprise on the bill. I set up alerts by email and Slack for when I've spent 80% of it, when I've spent all of it, and when Azure thinks I'll spend all of it before the month ends.

It only warns me, there's no stop loss: if I go over the budget, everything keeps running and I keep paying.

## Decisions

I wrote down the big decisions of this project as ADRs (architecture decision records). Each one explains what I chose, what other options I had and why I didn't pick them. They're all in [docs/ADR_en](docs/ADR_en/README.md).

- **No password for the pipeline:** it authenticates with OIDC and a managed identity, so there's no secret that can leak or expire ([ADR-001](docs/ADR_en/ADR-001.md)).
- **The bootstrap state stays on my Mac:** that file has sensitive data in plain text, so I keep it where the pipeline can't reach it ([ADR-002](docs/ADR_en/ADR-002.md)).
- **The state storage is open to the internet, but not to everyone:** the pipeline runs on Microsoft's machines, outside my network, so it has to reach it from there. Entra ID and roles decide who gets in ([ADR-003](docs/ADR_en/ADR-003.md)).
- **The pipeline can't grant roles:** if it could, anyone who got into it could give themselves more access. I grant all the roles myself from `bootstrap/` ([ADR-004](docs/ADR_en/ADR-004.md)).
- **The Key Vault is open to the internet too:** it's the same reason and the same protection as the state storage ([ADR-005](docs/ADR_en/ADR-005.md)).
- **I sign in to the VMs with my Entra ID account, not with an SSH key:** that's why I pay for Bastion Basic instead of using the free one. The SSH key is only for emergencies ([ADR-006](docs/ADR_en/ADR-006.md)).

## Known issues

- **Self-signed certificate:** Key Vault issues the TLS certificate itself, so browsers show a warning when you open the site. A real site would use a certificate from a trusted certificate authority.
- **Key Vault roles cover the whole resource group:** the vault doesn't exist yet when `bootstrap/` runs, so the roles are granted on `rg-lab-dev`. As a result, `id-web` can also read the Slack webhook and `id-logic` can read the certificate. Acceptable with one vault ([ADR-004](docs/ADR_en/ADR-004.md)).
- **My Owner account can get around the limits:** without a data role, Owner can't read the Key Vault or the state storage. It could grant itself one, but that shows up in the Activity log, and in `rg-lab-dev` it's also configured to send a Slack alert. On the VMs, the Owner role alone doesn't allow signing in with Entra ID, but it can reset the admin's SSH key or run commands as root through VM extensions.
- **The role-assignment alert only watches `rg-lab-dev`:** a new role assignment on `rg-tfstate`, where the state and `id-pipeline` live, wouldn't send an alert.

## Future improvements

- **Second region:** deploy the web tier in two regions, keeping the zones in each, behind a global load balancer (Azure global Load Balancer or Front Door).
- **Dev and prod environments:** one multi-stage pipeline that deploys both, with an approval before prod.
- **Pull request validation:** run plan, TFLint and Checkov on every pull request before it can merge.
- **Private agents:** a Managed DevOps Pool with VNet injection, so the agents run inside my VNet and the state storage and Key Vault can turn public access off (private endpoints).
- **Emergency access accounts:** two Entra ID breakglass accounts with FIDO2 keys, excluded from Conditional Access, with an alert on every sign-in.
- **Separate plan and apply identities:** a read-only identity for plan, so a pull request on its own can never change anything.
- **One vault per application:** the TLS certificate and the Slack webhook in separate vaults, with roles granted on each vault, so `id-web` and `id-logic` only reach their own secret.
- **Subscription-wide role alert:** watch for new role assignments across the whole subscription, not just `rg-lab-dev`, created from `bootstrap/` since the pipeline has no rights at that level.
