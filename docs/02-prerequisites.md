# 2. Prerequisites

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
| Azure CLI | 2.70+ | `winget install Microsoft.AzureCLI`, then `az upgrade` |
| Git | any | `winget install Git.Git` |
| VS Code + YAML extension | optional | Autocomplete for the configuration file |

The script below installs the rest: Bicep, the `aigateway` Azure CLI extension, and the `powershell-yaml` and `Pester`
PowerShell modules.

## Step 1: get the code and sign in

```powershell
git clone https://github.com/<you>/azure-ai-landing-zone.git
cd azure-ai-landing-zone
az login --tenant <tenant-id>
```

## Step 2: fill in your environment values (`config/landing-zone.env`)

The configuration file reads subscription IDs, the tenant ID, object IDs and the alert email from **environment
values**, written as `${env:NAME}`. That keeps them out of Git. You enter them **once**, in one file:

```powershell
Copy-Item config/landing-zone.env.example config/landing-zone.env
code config/landing-zone.env        # or notepad config/landing-zone.env
```

Fill in each value (no quotes needed):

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
AILZ_TENANT_ID=5e8a1c2d-3b4f-4a6e-9c0d-1f2e3a4b5c6d
AILZ_HUB_SUBSCRIPTION_ID=7f3b2a10-1c2d-4e5f-8a9b-0c1d2e3f4a5b
AILZ_CORP_SUBSCRIPTION_ID=4a6c8e00-2b3d-4f5a-9c1e-3d5f7a9b1c3e
AILZ_OPERATOR_OBJECT_ID=3c5e7a90-2b4d-4f6a-9e8c-1b3d5f7a9c1e
AILZ_ALERT_EMAIL=ai-platform-team@contoso.com
AILZ_JUMPBOX_PASSWORD=
```

How it works:

- **Every script loads `config/landing-zone.env` automatically.** You don't set anything in PowerShell, and a new
  window works straight away.
- **Git ignores `config/landing-zone.env`**, so your IDs and emails are never committed. Only the empty
  `landing-zone.env.example` is in the repository.
- **Values already set in your PowerShell session win** over the file (useful in pipelines).
- **The pre-check reports any value the configuration needs that is still empty**, by name.
- If you wrote the IDs directly into `config/landing-zone.yaml` (for example with the wizard), the `.env` file is
  optional.

## Step 3: run the prerequisites script

```powershell
./scripts/Initialize-Prerequisites.ps1 -Config config/landing-zone.yaml
```

![Running the prerequisites script: tools, sign-in, resource providers, then a second run](media/prerequisites.svg)

The animation shows a first run (one provider still to register) and a second run (nothing left to do). IDs are fictitious.

It checks the tools, confirms you're signed in to the tenant in the configuration, and registers these resource
providers in **every subscription the configuration names**:

`Microsoft.ApiManagement`, `Microsoft.CognitiveServices`, `Microsoft.App`, `Microsoft.DocumentDB`, `Microsoft.Search`,
`Microsoft.Storage`, `Microsoft.KeyVault`, `Microsoft.ContainerRegistry`, `Microsoft.Network`, `Microsoft.Compute`,
`Microsoft.DevTestLab`, `Microsoft.OperationalInsights`, `Microsoft.Insights`, `Microsoft.Monitor`,
`Microsoft.AlertsManagement`, `Microsoft.ManagedIdentity`, `Microsoft.Consumption`.

Expected result: `Prerequisites are ready.` It's safe to run again at any time.

Next: [Pre-check](03-precheck.md).