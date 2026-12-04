# 3. Prepare Azure and pre-check

Two steps, both after the configuration is written: prepare the subscriptions the file names, then validate the file
and your Azure environment.

## Step 1: prepare Azure (prerequisites script)

```powershell
./scripts/Initialize-Prerequisites.ps1 -Config config/landing-zone.yaml
```

![Running the prerequisites script: tools, sign-in, resource providers, then a second run](media/prerequisites.svg)

The animation shows a first run (one provider still to register) and a second run (nothing left to do). IDs are fictitious.

It needs the configuration, because it reads which subscriptions to prepare. It checks the tools, installs Bicep, the
`aigateway` CLI extension and the PowerShell modules, confirms you're signed in to the tenant in the configuration, and
registers these resource providers in **every subscription the configuration names**:

`Microsoft.ApiManagement`, `Microsoft.CognitiveServices`, `Microsoft.App`, `Microsoft.DocumentDB`, `Microsoft.Search`,
`Microsoft.Storage`, `Microsoft.KeyVault`, `Microsoft.ContainerRegistry`, `Microsoft.Network`, `Microsoft.Compute`,
`Microsoft.DevTestLab`, `Microsoft.OperationalInsights`, `Microsoft.Insights`, `Microsoft.Monitor`,
`Microsoft.AlertsManagement`, `Microsoft.ManagedIdentity`, `Microsoft.Consumption`.

Expected result: `Prerequisites are ready.` It's safe to run again at any time.

## Step 2: run the pre-check

The pre-check validates your configuration **and** your Azure environment before anything is created. It changes
nothing. Run it after every change to the configuration.

```powershell
./scripts/Test-LandingZoneConfig.ps1 -Config config/landing-zone.yaml
```

Add `-SkipAzureChecks` to check only the file (useful offline or in a pull request).

![Running the pre-check: a quick offline check, a full check that finds a restricted VM size, and the full check passing after the fix](media/precheck.svg)

The animation shows three real runs against this landing zone (IDs are fictitious): the quick offline check, a full check that finds the jumpbox VM size restricted in the region, and the full check passing after changing `jumpbox.vmSize`.

## What it checks

| Area | Checks |
|---|---|
| Configuration | Required values for each choice (for example `hub.existing.vnetId` when `hub.mode: existing`), valid modes, workload name, gateway name ≤ 24 characters, Foundry names ≤ 64, test aliases off in prod |
| Combinations | `hub.mode: none` needs `placement: perEnvironment`; an existing hub with `placement: hub` needs a free gateway subnet |
| Address plan | No overlap between the hub, a dedicated gateway VNet and every spoke; the gateway subnet is inside the hub; spokes are /21 or larger |
| Access | You're signed in to the configured tenant; in every subscription you have Owner, or Contributor plus an RBAC administrator role |
| Existing hub | The VNet exists; all 9 `privatelink.*` zones exist in the DNS zone resource group |
| Existing spokes | The VNet exists; an existing agent subnet is delegated to `Microsoft.App/environments` |
| Region | AI Gateway is offered in every region used |
| Quota | Model capacity of **all environments in the same subscription and region together** fits the free quota |
| VM capacity | The jumpbox size is offered and not restricted for your subscription in that region |

## Reading the result

```text
==> Address plan
    OK  No overlap across 3 ranges: hub 10.0.0.0/22; dev spoke 10.10.0.0/21; prod spoke 10.11.0.0/21
==> Regions, capacity and quota
    OK  dev: OpenAI.GlobalStandard.gpt-5-mini needs 100 (all environments in this subscription and region), 1949 free
    OK  dev: jumpbox size Standard_D2as_v6 is available

Pre-check PASSED. Next: ./scripts/Deploy-LandingZone.ps1 -Config <file> -WhatIf
```

Errors are marked `XX` and stop the deployment; warnings (`!!`) are things to review.

| Common error | Fix |
|---|---|
| `Address overlap` | Change the `addressSpace` of one of the ranges |
| `needs N, only M free` | Lower `capacity` in `foundry.models`, or request quota in the Foundry portal |
| `VM size ... is restricted` | Set `jumpbox.vmSize` to another size, or use another region |
| `you need Owner, or Contributor plus ...` | Ask for the role on that subscription |
| `Private DNS zones missing` | Create the listed zones in your hub's DNS resource group |

## Existing hub: firewall rules

When you bring your own hub, your firewall controls the landing zone's egress. Allow these, **from every spoke range
and from the AI Gateway subnet**:

| Rule | Protocol / port | Destination | Why |
|---|---|---|---|
| Azure services | TCP 443 | Service tags `AzureCloud`, `AzureActiveDirectory`, `AzureFrontDoor.FirstParty` (on the firewalls we create: `firewall.azureServiceTags`; `AzureCloud` is every Azure public IP, so narrow it for production, see the example configuration) | Foundry, Agent Service, identity |
| **AI Gateway token counters** | **TCP 6380** | `AzureCloud` | The gateway keeps token-limit counters in a managed Redis. Without this rule token limits never return 429. Source: the AI Gateway subnet only (the firewalls we create allow no other source) |
| FQDNs | HTTPS 443 / HTTP 80 | `learn.microsoft.com` (MCP), `*.ai.gateway.azure.com`, `mcr.microsoft.com`, `*.data.mcr.microsoft.com`, `login.microsoftonline.com`, `management.azure.com`, `misecfg.msidentity.com`, Windows Update and package sites (full list in `infra/network/firewall.bicep`) | MCP backends, containers, identity, jumpbox tools |
| NTP | UDP 123 | any | Time sync |
| Jumpbox portal browsing | HTTPS 443 / HTTP 80 | `adminBrowsingFqdns` in `infra/network/firewall.bicep` (`ai.azure.com`, `*.azure.com`, sign-in, certificate checks) | Engineers using the Foundry and Azure portals on the jumpbox. Source: the jumpbox subnet only |
| Jumpbox to spokes | TCP 443, 3389 | Every spoke range | One jumpbox can test every environment |
| Dedicated gateway to spokes | TCP 443 | Every spoke range | Placement `dedicated` only: the gateway reaches each environment's Foundry private endpoint |
| **SNAT for private ranges** | (setting) | Always translate the source, or include the gateway and jumpbox paths | Placement `dedicated`, or a jumpbox reaching another spoke: the traffic crosses the hub between two VNets that aren't peered with each other, so without SNAT the reply has no route back and is dropped. In an Azure Firewall policy: *Private IP ranges (SNAT)*, set to always perform SNAT |

With `hub.mode: new`, the connectivity layer creates all of these for you (SNAT: `firewall.snatPrivateTraffic`).

Next: [Deploy](04-deploy.md).
