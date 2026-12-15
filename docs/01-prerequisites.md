# 1. Prerequisites

Do this first, before you write the configuration: the wizard, the template and the examples are in the repository,
the wizard needs you signed in to Azure, and the configuration reads its IDs from `deployments/contoso/landing-zone.env`.

## What you need before you start

| Item | Detail |
|---|---|
| **Subscriptions** | The ones your configuration names: hub (connectivity), AI Gateway (hub or dedicated), monitoring, and one per environment. Several roles can share a subscription |
| **Your role** | In every one of those subscriptions: **Owner**, or **Contributor + Role Based Access Control Administrator**. The landing zone creates role assignments |
| **Microsoft Entra** | Object IDs of the users or groups who get access (`access.runtimePrincipals`). The wizard can add you |
| **Model quota** | Enough for the models of every environment in the same subscription and region (they share quota). The pre-check verifies it |
| **A machine** | Windows, Linux or macOS with internet access |

## Tools

| Tool | Version | Install |
|---|---|---|
| PowerShell | 7.4+ | `winget install Microsoft.PowerShell` |
| Azure CLI | 2.75+ (the `aigateway` extension needs it) | `winget install Microsoft.AzureCLI`, then `az upgrade` |
| Git | any | `winget install Git.Git` |
| VS Code + YAML extension | optional | Autocomplete for the configuration file |

The prerequisites script checks all of these and offers to install whatever is missing, one item at a time (PowerShell 7
and the Azure CLI included, with `winget` or `brew`), plus Bicep, the `aigateway` Azure CLI extension, and the
`powershell-yaml` and `Pester` modules: see [Prepare Azure and pre-check](03-precheck.md).

## Get the code and sign in

```powershell
git clone https://github.com/amummarshh/azure-ai-landing-zone.git
cd azure-ai-landing-zone
az login --tenant <tenant-id>
```

## Ready for the next stage

- [ ] Subscriptions, roles, quota and Entra object IDs are known
- [ ] PowerShell, Azure CLI and Git are installed
- [ ] The repository is cloned and you are signed in with `az login --tenant <tenant-id>`

Next: [Configure](02-configure.md).
