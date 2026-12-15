# 3. Prepare Azure and pre-check

Two steps, both after the configuration is written: prepare the subscriptions the file names, then validate the file
and your Azure environment.

## Step 1: prepare Azure (prerequisites script)

**Command** (`<name>` is your deployment's name):

```powershell
./scripts/Initialize-Prerequisites.ps1 -Config <name>
```

Example, for the deployment `contoso`:

```powershell
./scripts/Initialize-Prerequisites.ps1 -Config contoso
```

![Running the prerequisites script: a new machine where Bicep and the aigateway extension are missing, each fixed after a yes, then a second run with everything ready](media/prerequisites.svg)

The animation replays real runs (IDs are fictitious): a new machine where Bicep and the `aigateway` extension are
missing and each is fixed after a `y`, then a second run where everything is ready.

It checks every prerequisite **one item at a time**. When an item is missing it says what's missing and asks whether
to fix it for you:

```text
    ..  Azure CLI extension: aigateway is not installed (the scripts use it for the AI Gateway; it's a preview extension, installed with Microsoft's installer https://aka.ms/aigateway-cli-install-ps)
        Download and run the installer for you? [y] yes / [n] no: y
Installed 'aigateway' 1.0.0b34 successfully.
    OK  Azure CLI extension: aigateway 1.0.0b34
```

`y` fixes it and checks that the fix worked; `n` skips it and the report gives you the command to do it yourself.

`<name>` is your deployment's name, for example `contoso`.

| Item | Checked | Offered fix |
|---|---|---|
| PowerShell 7 | Version (the script starts in Windows PowerShell 5.1 too) | Install with `winget` or `brew`; then open a new terminal, run `pwsh` and the script again |
| Azure CLI | Installed, version 2.75+ | Install with `winget` or `brew`, or `az upgrade` |
| Bicep | Installed | `az bicep install` |
| `aigateway` CLI extension | Installed | Microsoft's installer (preview extension, not in the CLI extension index): downloads a pinned version and checks its SHA-256 |
| On-demand CLI extensions | The CLI installs extensions a command needs without asking | `az config set extension.use_dynamic_install=yes_without_prompt` |
| `powershell-yaml`, `Pester` | Installed, minimum version | `Install-Module -Scope CurrentUser` |
| Configuration | Loads; every `${env:...}` value is set | You fill `deployments/<name>/landing-zone.env` |
| Azure sign-in | Signed in, to the tenant in the configuration | `az login --tenant <tenant>` (a browser opens) |
| Subscriptions | Every subscription in the configuration is visible to you | You ask for access |
| Resource providers | 18 providers registered in **every subscription the configuration names** | Registers the missing ones and waits for Azure (1-5 min). If you lack the permission or a policy blocks it, it says so |
| Public IP feature (new hub only) | `Microsoft.Network/AllowBringYourOwnPublicIpAddress` registered in the **connectivity subscription**. Some subscriptions refuse the firewall and Bastion public IPs without it (`SubscriptionNotRegisteredForFeature`) | Registers it, waits until Azure reports `Registered`, then registers `Microsoft.Network` again to apply it |

The providers: `Microsoft.ApiManagement`, `Microsoft.CognitiveServices`, `Microsoft.App`, `Microsoft.DocumentDB`,
`Microsoft.Search`, `Microsoft.Storage`, `Microsoft.KeyVault`, `Microsoft.ContainerRegistry`, `Microsoft.Network`,
`Microsoft.Compute`, `Microsoft.DevTestLab`, `Microsoft.OperationalInsights`, `Microsoft.Insights`, `Microsoft.Monitor`,
`Microsoft.AlertsManagement`, `Microsoft.ManagedIdentity`, `Microsoft.Consumption`, `Microsoft.Portal` (the dashboard).

To register the public IP feature yourself, run these in order. First register the feature:

```powershell
az feature register --namespace Microsoft.Network --name AllowBringYourOwnPublicIpAddress --subscription <connectivity-subscription-id>
```

Then check it until it reports `Registered` (a few minutes):

```powershell
az feature show --namespace Microsoft.Network --name AllowBringYourOwnPublicIpAddress --subscription <connectivity-subscription-id> --query properties.state -o tsv
```

```text
Registered
```

Then apply it to the network provider:

```powershell
az provider register --namespace Microsoft.Network --subscription <connectivity-subscription-id>
```

It ends with a report of every item: **Ready** (already fine), **Fixed** (fixed now), **Declined** (you said no),
**Failed** (the fix didn't work, with the reason) or **Action needed** (only you can do it). Expected result:
`All N prerequisites are met.` It's safe to run again at any time.

Options: `-Yes` fixes everything without asking (signing in still needs you); `-NonInteractive` only reports.

## Step 2: run the pre-check

The pre-check validates your configuration **and** your Azure environment before anything is created. Run it after
every change to the configuration. It changes nothing in your landing zone, with two exceptions that it announces:

- To find AI Search capacity it creates a temporary AI Search service and deletes it right away (there is no other way
  to know; see [When something has no capacity](#when-something-has-no-capacity)).
- When you confirm an alternative it offers, it writes that value to your configuration file.

**Command** (`<name>` is your deployment's name):

```powershell
./scripts/Test-LandingZoneConfig.ps1 -Config <name>
```

Example, for the deployment `contoso`:

```powershell
./scripts/Test-LandingZoneConfig.ps1 -Config contoso
```

Add `-SkipAzureChecks` to check only the file (useful offline or in a pull request), `-SkipCapacityTest` to skip the
temporary AI Search service, and `-NonInteractive` to never ask (pipelines never ask).

![Running the pre-check: a quick offline check, a full check that offers an alternative jumpbox size and AI Search region and saves them after a yes, and a rerun that passes](media/precheck.svg)

The animation shows three real runs against this landing zone (IDs are fictitious): the quick offline check; a full
check where the jumpbox size is restricted and East US 2 is out of AI Search capacity, so it offers an available size
and tests East US, and saves both after a `y`; and a rerun that passes.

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
| Quota | Model capacity of **all environments in the same subscription and region together** fits the free quota (the landing zone's own deployments count as free, so a rerun passes) |
| VM capacity | The jumpbox size is offered, not restricted for your subscription in that region, and within vCPU quota |
| Resources | Every resource the deployment creates is offered in its region, global names are free, nothing soft-deleted blocks a name |
| Cosmos DB | New accounts are allowed for your subscription in its region |
| AI Search capacity | A temporary service can be created in its region (skipped once AI Search is deployed) |

## Reading the result

```text
==> Address plan
    OK  No overlap across 3 ranges: hub 10.0.0.0/22; dev spoke 10.10.0.0/21; prod spoke 10.11.0.0/21
==> Regions, capacity and quota
    OK  dev: OpenAI.GlobalStandard.gpt-5-mini needs 100 (all environments in this subscription and region), 1949 free
    OK  dev: jumpbox size Standard_D2as_v6 is available

Pre-check PASSED. Next: ./scripts/Deploy-LandingZone.ps1 -Config contoso -WhatIf
```

Errors are marked `XX` and stop the deployment; warnings (`!!`) are things to review.

| Common error | Fix |
|---|---|
| `Address overlap` | Change the `addressSpace` of one of the ranges |
| `... Looking for an alternative.` | Answer `y` to the alternative you want (see [When something has no capacity](#when-something-has-no-capacity)) |
| `no alternative was accepted ... Don't deploy yet` | Request the capacity or quota as printed, or add `data.alternativeRegions`, then run again |
| `you need Owner, or Contributor plus ...` | Ask for the role on that subscription |
| `Private DNS zones missing` | Create the listed zones in your hub's DNS resource group |

## When something has no capacity

Some resources can run out of capacity or quota in a region, and the pre-check doesn't stop at the first "no". It looks
for an alternative, in order, and asks you to confirm each one it finds:

| Resource | How the pre-check knows | Alternatives it offers, in order | Saved to |
|---|---|---|---|
| AI Search | Creates a temporary service (refused at once when the region is full), deletes it | The environment's region, then `data.alternativeRegions` (empty: the nearest regions) | `data.searchLocation` |
| Cosmos DB | Region access for your subscription (Azure API) | Same as AI Search | `data.cosmosLocation` |
| Jumpbox | Size restrictions and vCPU quota | The next available 2 vCPU size | `jumpbox.vmSize` |
| Models | Quota per deployment type | The other deployment type (Global ↔ Data zone), then a lower capacity | `foundry.models.<model>.skuName` / `capacity` |

Only AI Search and Cosmos DB can move to another region: the Foundry account must be in the VNet's region. Their
private endpoints stay in the spoke, so traffic stays private. Once a service is deployed its region is fixed and the
check is skipped.

```text
    !!  Environment prod (AI Search): eastus2: no capacity (InsufficientResourcesAvailable). Looking for an alternative.
    ..  Testing AI Search (standard) capacity in eastus: creating a temporary service srchtestailz26p0bs0, deleted right after (about 3 min)
    ->  AI Search in eastus: has capacity (Azure accepted a test service; deleted again)
        Use it? This sets environments.prod.data.searchLocation = eastus in deployments/contoso/landing-zone.yaml. [y] yes / [n] no, look for another: y
    OK  Saved: searchLocation: eastus
```

- **`y`**: the value is written to your configuration file (comments and layout are kept) and the pre-check goes on.
- **`n`**: it tests the next option. When you've declined (or Azure refused) every option, the pre-check fails and says
  how to get capacity. Don't deploy until it passes:

```text
    XX  Environment prod (AI Search): eastus2: no capacity, and no alternative was accepted (not available: AI Search in westus (no capacity); declined: AI Search in centralus, AI Search in northcentralus). Don't deploy yet: open an Azure support request for AI Search capacity (Azure portal > Help + support > Create a support request > Service and subscription limits (quotas) > Azure AI Search) naming the region and the SKU (standard), or add regions to environments.prod.data.alternativeRegions. Then run the pre-check again.
```

In a pipeline (or with `-NonInteractive`) nothing is asked: the first working alternative is reported as an error
with the value to set.

The AI Search test costs a few cents and takes about 3 minutes per region tried. A region that had capacity is
remembered for 12 hours (`.generated/capacity-tests.json`), so running the pre-check again doesn't repeat the test.
Capacity can still run out between the pre-check and the deployment; the deploy script then says so and points back
to the pre-check.

## Existing hub: firewall rules

When you bring your own hub, your firewall controls the landing zone's egress. Allow these, **from every spoke range
and from the AI Gateway subnet**:

| Rule | Protocol / port | Destination | Why |
|---|---|---|---|
| Azure services | TCP 443 | Service tags `AzureCloud`, `AzureActiveDirectory`, `AzureFrontDoor.FirstParty` (on the firewalls we create: `firewall.azureServiceTags`; `AzureCloud` is every Azure public IP, so narrow it for production, see the example configuration) | Foundry, Agent Service, identity |
| **AI Gateway token counters** | **TCP 6380** | `AzureCloud` | The gateway keeps token-limit counters in a managed Redis. Without this rule token limits never return 429. Source: the AI Gateway subnet only (the firewalls we create allow no other source) |
| FQDNs | HTTPS 443 / HTTP 80 | `learn.microsoft.com` (MCP), `*.ai.gateway.azure.com`, `mcr.microsoft.com`, `*.data.mcr.microsoft.com`, `packages.aks.azure.com`, `acs-mirror.azureedge.net`, `login.microsoftonline.com`, `management.azure.com`, `misecfg.msidentity.com`, Windows Update and package sites (full list in `infra/network/firewall.bicep`) | MCP backends, containers, Container Apps nodes, identity, jumpbox tools |
| NTP | UDP 123 | any | Time sync |
| Jumpbox portal browsing | HTTPS 443 / HTTP 80 | `adminBrowsingFqdns` in `infra/network/firewall.bicep` (`ai.azure.com`, `*.azure.com`, sign-in, certificate checks) | Engineers using the Foundry and Azure portals on the jumpbox. Source: the jumpbox subnet only |
| Jumpbox web browsing (optional) | HTTPS 443 / HTTP 80 | `*` (any website) | Installing tools and reading documentation on the jumpbox (`firewall.jumpboxInternetAccess`, on by default for a new hub). Source: the jumpbox subnet only |
| Jumpbox to spokes | TCP 443, 3389 | Every spoke range | One jumpbox can test every environment |
| Dedicated gateway to spokes | TCP 443 | Every spoke range | Placement `dedicated` only: the gateway reaches each environment's Foundry private endpoint |
| **SNAT for private ranges** | (setting) | Always translate the source, or include the gateway and jumpbox paths | Placement `dedicated`, or a jumpbox reaching another spoke: the traffic crosses the hub between two VNets that aren't peered with each other, so without SNAT the reply has no route back and is dropped. In an Azure Firewall policy: *Private IP ranges (SNAT)*, set to always perform SNAT |

With `hub.mode: new`, the connectivity layer creates all of these for you (SNAT: `firewall.snatPrivateTraffic`).

Next: [Deploy](04-deploy.md).
