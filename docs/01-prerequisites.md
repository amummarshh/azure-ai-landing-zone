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

## Step 1: get the code and sign in

```powershell
git clone https://github.com/amummarshh/azure-ai-landing-zone.git
cd azure-ai-landing-zone
az login --tenant <tenant-id>
```

## Step 2: your environment values (`landing-zone.env`)

Each landing zone you deploy has its own folder, `deployments/<name>/` (see [One folder per deployment](02-configure.md#one-folder-per-deployment)).
When you start from a template, its configuration reads subscription IDs, the tenant ID, object IDs and the alert
email from **environment values**, written as `${env:NAME}`, in the folder's `landing-zone.env`. Create the folder
(here called `contoso`) and open the file:

**Command** (`<name>` is your deployment's name):

```powershell
./scripts/New-LandingZoneConfig.ps1 -Name <name> -FromTemplate example
```

Example, for the deployment `contoso`:

```powershell
./scripts/New-LandingZoneConfig.ps1 -Name contoso -FromTemplate example
```

**Command** (`<name>` is your deployment's name):

```powershell
code deployments/<name>/landing-zone.env        # or notepad deployments/<name>/landing-zone.env
```

Example, for the deployment `contoso`:

```powershell
code deployments/contoso/landing-zone.env        # or notepad deployments/contoso/landing-zone.env
```

With the wizard instead (`./scripts/New-LandingZoneConfig.ps1 -Name contoso`), your answers go straight into the
configuration and you can skip this step.

Fill in each value between the quotes (`KEY="value"`):

| Value | What to enter | How to find it |
|---|---|---|
| `AILZ_TENANT_ID` | Your Microsoft Entra tenant ID | `az account show --query tenantId -o tsv` |
| `AILZ_HUB_SUBSCRIPTION_ID` | The connectivity subscription for the hub (and the AI Gateway with placement `hub`) | `az account list -o table` |
| `AILZ_CORP_SUBSCRIPTION_ID` | The landing zone subscription for the environments | `az account list -o table` |
| `AILZ_OPERATOR_OBJECT_ID` | Your own object ID: you get access to the environments' models and Foundry projects | `az ad signed-in-user show --query id -o tsv` |
| `AILZ_ALERT_EMAIL` | Who receives alerts and budget notifications. **Budgets are created only when it is set** | — |
| `AILZ_JUMPBOX_PASSWORD` | Optional. Leave empty to be asked at deployment (recommended) | — |
| `AILZ_DEV_SUBSCRIPTION_ID`, `AILZ_PROD_SUBSCRIPTION_ID`, `AILZ_AI_PLATFORM_SUBSCRIPTION_ID` | Only if you start from an example in `config/examples/` that uses them | `az account list -o table` |

Example:

```ini
AILZ_TENANT_ID="5e8a1c2d-3b4f-4a6e-9c0d-1f2e3a4b5c6d"
AILZ_HUB_SUBSCRIPTION_ID="7f3b2a10-1c2d-4e5f-8a9b-0c1d2e3f4a5b"
AILZ_CORP_SUBSCRIPTION_ID="4a6c8e00-2b3d-4f5a-9c1e-3d5f7a9b1c3e"
AILZ_OPERATOR_OBJECT_ID="3c5e7a90-2b4d-4f6a-9e8c-1b3d5f7a9c1e"
AILZ_ALERT_EMAIL="ai-platform-team@contoso.com"
AILZ_JUMPBOX_PASSWORD=""
```

How it works:

- **Every script run with `-Config contoso` loads `deployments/contoso/landing-zone.env` automatically.** You don't set
  anything in PowerShell, and a new window works straight away.
- **Each deployment has its own env file.** Values loaded from one deployment's file are cleared when a script loads
  another deployment, even in the same PowerShell window, so deployment 1 never runs with deployment 2's IDs.
- **Git ignores `deployments/`**, so your IDs and emails are never committed. Only the template
  `config/landing-zone.env.example` is in the repository.
- **Values you set yourself in your PowerShell session win** over the file (useful in pipelines).
- **The pre-check reports any value the configuration needs that is still empty**, by name.
- If you wrote the IDs directly into `deployments/contoso/landing-zone.yaml` (for example with the wizard), the `.env` file is
  optional.

## Ready for the next stage

- [ ] Subscriptions, roles, quota and Entra object IDs are known
- [ ] PowerShell, Azure CLI and Git are installed
- [ ] The repository is cloned and you are signed in with `az login --tenant <tenant-id>`
- [ ] Your deployment folder exists (`deployments/contoso/`), and its `landing-zone.env` is filled in if you started from a template

Next: [Configure](02-configure.md).
