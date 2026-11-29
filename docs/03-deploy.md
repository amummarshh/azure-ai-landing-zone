# 3. Deploy from your machine

Use this for the first deployment, for testing changes before a pull request, or when you don't use the pipeline.
The pipeline runs exactly the same scripts.

## 3.1 Choose the parameters

`params/dev.bicepparam` and `params/prod.bicepparam` hold every setting. IDs that identify your tenant are read from
environment variables, so the files contain no subscription or object IDs.

| Setting | Default (dev) | Notes |
|---|---|---|
| `location` | `eastus2` | Must offer AI Gateway, Agent Service and the models |
| `networkMode` | `hubSpoke` (from `NETWORK_MODE`) | `standalone` deploys a firewall, Bastion and DNS zones in the spoke |
| `hub` | `rg-hub-eus2` in `HUB_SUBSCRIPTION_ID` | Only used in hubSpoke mode |
| `spokeAddressSpace` | `10.10.0.0/21` (prod `10.11.0.0/21`) | Must not overlap the hub or other spokes |
| `models` | gpt-5-mini, gpt-5-mini-dz, text-embedding-3-large | Name, version, SKU, capacity |
| `governance.tokensPerMinutePerCaller` | 20,000 | On each backend model and at gateway scope |
| `governance.tokensPerDayPerCaller` | 1,000,000 | On each alias |
| `governance.requestsPerMinutePerCaller` | 120 | Gateway scope, models and MCP servers |
| `governance.mcpCallsPerMinutePerCaller` | 30 | On each MCP server |
| `governance.costPerCallerPerDay` | $5 | On the chat alias |
| `governance.gatewayCostPerCallerPerDay` | $10 | Gateway scope, across all models |
| `governance.subscriptionMonthlyBudget` | 1,500 | Azure budget with email alerts at 80% actual and 100% forecast |
| `governance.contentSafetySeverity` | `Medium` | Lowest severity blocked; `Low` is strictest |
| `governance.allowedClientCidrs` | `[]` | Gateway IP filter. Empty turns it off |
| `searchLocation` | empty (from `SEARCH_LOCATION`) | AI Search region when the main region is out of Search capacity |
| `features.jumpbox` | dev `true`, prod `false` | Windows jumpbox in the spoke |
| `features.gatewayConnection` | dev `true`, prod `false` | Foundry project connection to the gateway (Emerging) |
| `features.testAliases` | dev `true`, prod `false` | Tiny-limit aliases the smoke tests use. Never in prod |
| `features.containerRegistry` / `containerAppsEnvironment` | dev `false`, prod `true` | Workload hosting |
| `features.gatewayInboundPrivateEndpoint` | `false` | Needs Microsoft approval (see prerequisites) |

## 3.2 Set the environment variables

```powershell
$env:HUB_SUBSCRIPTION_ID     = '<connectivity-subscription-id>'   # hubSpoke only
$env:RUNTIME_ACCESS_GROUP_ID = '<RUNTIME_ACCESS_GROUP_ID from 03-New-Identities.ps1>'
$env:BUDGET_CONTACT_EMAILS   = 'platform-team@contoso.com'        # optional, comma-separated
$env:SEARCH_LOCATION         = ''                                 # optional: AI Search region if the main region is out of capacity
:JUMPBOX_ADMIN_USERNAME  = 'azureadmin'
$env:JUMPBOX_ADMIN_PASSWORD  = Read-Host -MaskInput 'Jumpbox password (12+ chars, upper, lower, digit, symbol)'
```

`DEPLOYER_PRINCIPAL_ID` and `DEPLOYER_PRINCIPAL_TYPE` are set by the deploy script from your sign-in.

## 3.3 Preview

```powershell
./scripts/Deploy-LandingZone.ps1 -Environment dev -SubscriptionId <landing-zone-subscription-id> -WhatIf
```

The preview lists every resource the deployment creates or changes. On the first run that's about 90 resources.

## 3.4 Deploy

```powershell
./scripts/Deploy-LandingZone.ps1 -Environment dev -SubscriptionId <landing-zone-subscription-id> -PostDeployment
```

The first deployment takes 30 to 45 minutes; Foundry network injection, the capability hosts and the gateway take
the longest. The deployment is named `ailz-dev`; every script reads its outputs by that name.

It creates four resource groups (`<base>` is `ailz-dev-eus2`):

| Resource group | Contents |
|---|---|
| `rg-<base>-network` | Spoke VNet, NSGs, route table, private endpoints, jumpbox; standalone: firewall, Bastion, DNS zones |
| `rg-<base>-ai` | `aif-<base>-models-*` (model deployments), `aif-<base>-agents-*` with project `agents`, Cosmos DB, AI Search, Storage, Key Vault |
| `rg-<base>-gateway` | `aigw-<base>` with provider `foundry`, aliases, MCP server `learn`, role assignments |
| `rg-<base>-ops` | Identities, Log Analytics, Application Insights, App Configuration |

### What the post-deployment script does

Two settings can't be owned by an ARM deployment, so `scripts/Invoke-PostDeployment.ps1` applies them right after
it. Both are defined in Bicep:

1. **Gateway baseline policies.** `governance/gateway-baseline.bicep` builds the policy list. The gateway keeps
   gateway-scope policies on its `default` workspace, which accepts PATCH but not PUT, so the script merges the list
   into the workspace with a PATCH and keeps any policy types it doesn't manage.
2. **OpenTelemetry export.** Azure creates the Application Insights OTLP endpoints and their Data Collection Rule a
   few minutes after the component. The script waits for them, grants the gateway Monitoring Metrics Publisher on the
   rule, then deploys `observability/otel-export.bicep`.

You can run it again at any time:

```powershell
./scripts/Invoke-PostDeployment.ps1 -DeploymentName ailz-dev
```

## 3.5 Test

```powershell
./scripts/Invoke-SmokeTest.ps1 -DeploymentName ailz-dev
```

See [Validate](05-validate.md) for what each test proves.
