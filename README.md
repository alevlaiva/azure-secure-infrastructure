# Azure Secure Infrastructure

Infrastructure as Code (IaC) deployment of a zone-redundant web tier on Microsoft Azure,
provisioned with **Terraform** and delivered through an **Azure DevOps CI/CD pipeline**.
The pipeline authenticates to Azure with **OIDC workload identity federation**: no stored
secrets, and least-privilege **RBAC** scoped to a single resource group.

**Tech stack:** Azure · Terraform · Azure DevOps (Repos, Pipelines) · Microsoft Entra ID · Linux

[![Architecture](docs/images/architecture.png)](docs/images/architecture.png)

## Repository structure

```
.
├── bootstrap/   # One-time manual setup: state storage, pipeline identity, resource providers
├── infra/       # Terraform code
├── pipelines/   # Azure DevOps pipeline YAML
└── docs/
    └── images/  # Diagram and evidence screenshots
```

## Prerequisites

_TBD_

## Bootstrap

_TBD_

## Pipeline

_TBD_

## Identity & RBAC

_TBD_

## Network & security

_TBD_

## Monitoring

_TBD_

## Operations

_TBD_

## Decisions

_TBD_

## Known issues

_TBD_

## Future improvements

_TBD_
