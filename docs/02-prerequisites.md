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

## Run it

```powershell
git clone https://github.com/<you>/azure-ai-landing-zone.git
cd azure-ai-landing-zone
az login --tenant <tenant-id>
./scripts/Initialize-Prerequisites.ps1 -Config config/landing-zone.yaml
```

It checks the tools, confirms you're signed in to the tenant in the file, and registers these resource providers in
**every subscription the file names**:

`Microsoft.ApiManagement`, `Microsoft.CognitiveServices`, `Microsoft.App`, `Microsoft.DocumentDB`, `Microsoft.Search`,
`Microsoft.Storage`, `Microsoft.KeyVault`, `Microsoft.ContainerRegistry`, `Microsoft.Network`, `Microsoft.Compute`,
`Microsoft.DevTestLab`, `Microsoft.OperationalInsights`, `Microsoft.Insights`, `Microsoft.Monitor`,
`Microsoft.AlertsManagement`, `Microsoft.ManagedIdentity`, `Microsoft.Consumption`.

Expected result: `Prerequisites are ready.` It's safe to run again at any time.

## Values from environment variables

If your configuration uses `${env:NAME}` placeholders (the template does), set them in the same PowerShell window
before every script:

```powershell
$env:AILZ_TENANT_ID            = '<tenant-id>'
$env:AILZ_HUB_SUBSCRIPTION_ID  = '<connectivity-subscription-id>'
$env:AILZ_CORP_SUBSCRIPTION_ID = '<landing-zone-subscription-id>'
$env:AILZ_OPERATOR_OBJECT_ID   = (az ad signed-in-user show --query id -o tsv)
$env:AILZ_ALERT_EMAIL          = 'platform-team@contoso.com'
```

Next: [Pre-check](03-precheck.md).
