# 1. Prerequisites

Everything in this page is checked by one script at the end. Read it once, then run the script.

## Subscriptions

| Subscription | Holds | Needed for |
|---|---|---|
| **Landing zone** (for example dev) | The four landing zone resource groups | Always |
| **Connectivity** | The hub: VNet, firewall, Bastion, private DNS zones, Managed DevOps Pool | `networkMode = hubSpoke` (the default) |

In `standalone` mode the spoke brings its own firewall, Bastion and DNS zones, and you don't need a connectivity
subscription. The pipeline still needs somewhere to run its agents; see [Deploy with Azure Pipelines](04-pipeline.md).

## Permissions

| Who | Where | Role |
|---|---|---|
| You (the engineer doing the setup) | Landing zone subscription | **Owner**, or Contributor + Role Based Access Control Administrator |
| You | Connectivity subscription | **Owner**, or Contributor + Role Based Access Control Administrator |
| You | Microsoft Entra ID | Create groups and app registrations (default for members, unless your tenant restricts it) |
| You | Azure DevOps organization | Project Collection Administrator (you are, if you created the organization) |

The pipeline identity created in [Prepare the environment](02-prepare-environment.md) gets narrower roles: Contributor
and a constrained RBAC Administrator on the landing zone subscription, and Network Contributor on the hub resource group.

## Tools

| Tool | Version | Install |
|---|---|---|
| PowerShell | 7.4 or later | `winget install Microsoft.PowerShell` |
| Azure CLI | 2.70 or later | `winget install Microsoft.AzureCLI`, then `az upgrade` |
| Bicep CLI | latest, through the Azure CLI | `az bicep install` |
| Azure CLI extensions | `aigateway`, `azure-devops` | Installed by the scripts |
| Pester | 5.5 or later | Installed by the scripts |
| Git | any recent | `winget install Git.Git` |
| GitHub CLI (optional) | any recent | `winget install GitHub.cli` |

All scripts run in PowerShell 7 on Windows, Linux or macOS.

## Region and quota

The default region is **East US 2** (`eastus2`), with East US as the alternate. Check VM capacity too: the jumpbox and the DevOps pool agents are VMs, and some subscriptions have no VM capacity in East US. The region must offer AI Gateway,
Foundry Agent Service and the models. The default model capacities, per environment:

| Deployment | Model | SKU | Capacity (K TPM) |
|---|---|---|---|
| `gpt-5-mini` | gpt-5-mini 2025-08-07 | GlobalStandard | 50 (+1 for the dev test alias) |
| `gpt-5-mini-dz` (failover) | gpt-5-mini 2025-08-07 | DataZoneStandard | 50 |
| `text-embedding-3-large` | text-embedding-3-large 1 | GlobalStandard | 50 |

The failover deployment uses a different SKU on purpose. DataZoneStandard has its own quota pool, so throttling
on the primary doesn't throttle the failover.

## Optional: gateway inbound private endpoint

The gateway's outbound calls are always private. Its **inbound** private endpoint is a preview: open an Azure support
request (**Service**: Azure AI Gateway, **Summary**: *Enable private endpoints for Azure AI Gateway*) and wait until
this returns `Registered`:

```powershell
az feature show --namespace Microsoft.Network --name AllowPrivateEndpoints --query properties.state -o tsv
```

Then set `features.gatewayInboundPrivateEndpoint = true` in the parameters file.

## Run the check

```powershell
az login --tenant <tenant-id>
./scripts/bootstrap/01-Test-Prerequisites.ps1 `
  -DevSubscriptionId <landing-zone-subscription-id> `
  -ConnectivitySubscriptionId <connectivity-subscription-id> `
  -Location eastus2
```

The script checks tools, your roles, region support and quota, and registers any missing resource providers. It ends
with **All prerequisites are met**, or lists what to fix.
