# 8. Customize for your environment

Every setting lives in one of three places:

| Where | What goes there | Why |
|---|---|---|
| **Environment variables** (set in your shell, or a pipeline variable group) | IDs that identify your tenant: subscriptions, group IDs, an existing hub, secrets | Nothing tenant-specific or secret is committed to Git |
| **`params/<env>.bicepparam`** | Everything else for the landing zone: region, network ranges, models, limits, features, tags | Reviewed in pull requests like code |
| **`bootstrap/hub.bicepparam`** | The prerequisite hub (only if you deploy ours) | The hub is shared by every spoke |

You never need to edit the files under `infra/` to adapt the landing zone.

## 1. Subscriptions and tenant

| Setting | How to set it |
|---|---|
| Tenant | `az login --tenant <tenant-id>` |
| Landing zone subscription | `-SubscriptionId <id>` on `scripts/Deploy-LandingZone.ps1` (or `DEV_SUBSCRIPTION_ID`) |
| Connectivity (hub) subscription | `$env:HUB_SUBSCRIPTION_ID = '<id>'` |
| Who may call the gateway | `$env:RUNTIME_ACCESS_GROUP_ID = '<Entra group object ID>'` (created by `03-New-Identities.ps1`, or use your own group) |
| Budget alert recipients | `$env:BUDGET_CONTACT_EMAILS = 'a@contoso.com,b@contoso.com'` |
| Jumpbox credentials | `$env:JUMPBOX_ADMIN_USERNAME`, `$env:JUMPBOX_ADMIN_PASSWORD` |

## 2. Region

| Setting | Default | How to change it |
|---|---|---|
| Landing zone region | `eastus2` | `$env:LOCATION = 'swedencentral'` or edit `location` in the parameters file |
| AI Search region | same as above | `$env:SEARCH_LOCATION = '<region>'` when the main region is out of Search capacity |
| Hub region | `eastus2` | `location` in `bootstrap/hub.bicepparam` (keep it in the landing zone region) |

The region must offer AI Gateway, Foundry Agent Service, your models and VM capacity (jumpbox, DevOps pool agents).
`scripts/bootstrap/01-Test-Prerequisites.ps1 -Location <region>` checks gateway availability and model quota.

## 3. Network addresses

### Spoke (landing zone)

| Setting | Default | How to change it |
|---|---|---|
| Spoke address space | dev `10.10.0.0/21`, prod `10.11.0.0/21` | `$env:SPOKE_ADDRESS_SPACE = '172.20.8.0/21'`, or `spokeAddressSpace` in the parameters file |

Give one /21 that doesn't overlap the hub, other spokes or on-premises. The subnets are carved from it automatically:

| Subnet | Size | Position in the /21 | Example for `10.10.0.0/21` |
|---|---|---|---|
| `snet-agent` (Agent Service) | /24 | 1st /24 | `10.10.0.0/24` |
| `snet-aigw` (gateway private routing) | /24 | 2nd /24 | `10.10.1.0/24` |
| `snet-pe` (private endpoints) | /24 | 3rd /24 | `10.10.2.0/24` |
| `snet-apps` (Container Apps) | /24 | 4th /24 | `10.10.3.0/24` |
| `AzureFirewallSubnet` (standalone only) | /26 | 17th /26 | `10.10.4.0/26` |
| `AzureFirewallManagementSubnet` (standalone only) | /26 | 18th /26 | `10.10.4.64/26` |
| `AzureBastionSubnet` (standalone only) | /26 | 19th /26 | `10.10.4.128/26` |
| `snet-jumpbox` | /27 | 39th /27 | `10.10.4.192/27` |

To change sizes or positions, edit `subnetPrefixes` in `infra/network/vnet.bicep`.

### Hub: our prerequisite hub

Edit `bootstrap/hub.bicepparam`, then run `02-Deploy-Hub.ps1`:

| Setting | Default | Notes |
|---|---|---|
| `hubAddressSpace` | `10.0.0.0/22` | Firewall subnet first, so the firewall gets the 4th address (`10.0.0.4`) |
| `spokeAddressRanges` | `10.10.0.0/16`, `10.11.0.0/16` | Every spoke that egresses through this firewall. **Add each new spoke range** |
| `jumpboxSubnetRanges` | `10.10.4.192/27`, `10.11.4.192/27` | The `snet-jumpbox` of each spoke. Only these may browse the Azure and Foundry portals |
| `firewallSku` | `Basic` | `Standard` or `Premium` in production |

If you change `hubAddressSpace`, the firewall IP changes too. The script prints it; pass it as `HUB_FIREWALL_IP`.

### Hub: your existing hub

Skip `02-Deploy-Hub.ps1` and point the landing zone at your hub:

```powershell
$env:HUB_SUBSCRIPTION_ID            = '<connectivity-subscription-id>'
$env:HUB_VNET_ID                    = '/subscriptions/<sub>/resourceGroups/<rg>/providers/Microsoft.Network/virtualNetworks/<hub-vnet>'
$env:HUB_FIREWALL_IP                = '<hub firewall or NVA private IP>'
$env:HUB_DNS_ZONE_RESOURCE_GROUP_ID = '/subscriptions/<sub>/resourceGroups/<rg-with-privatelink-zones>'
```

Your hub must provide:

| Requirement | Detail |
|---|---|
| Private DNS zones | All 9 zones in `infra/modules/dns-zones.bicep`, in the resource group above. The deployment links each one to the spoke |
| Firewall rules for the spoke range | TCP 443 to `AzureCloud`, `AzureActiveDirectory`, `AzureFrontDoor.FirstParty`; the FQDN list in `infra/network/firewall.bicep` |
| **AI Gateway Redis** | **TCP 6380 to `AzureCloud`.** Without it, token limits never return 429 |
| Jumpbox portal browsing | The `adminBrowsingFqdns` list in `infra/network/firewall.bicep`, from the spoke's `snet-jumpbox` |
| Bastion | Basic or higher, to reach the jumpbox over the peering |
| Permissions | The deploying identity needs Network Contributor on the hub VNet and the DNS zone resource group (peering and zone links) |

### No hub at all

```powershell
$env:NETWORK_MODE = 'standalone'
```

The spoke deploys its own firewall, Bastion and private DNS zones. You don't need `HUB_*` variables.

## 4. Naming

| Setting | Default | Where |
|---|---|---|
| Prefix | `ailz` (max 6 characters) | `prefix` in the parameters file |
| Environment | `dev` / `prod` | `environmentName` in the parameters file |

Names follow `<type>-<prefix>-<env>-<region short>`, for example `aigw-ailz-dev-eus2` and `rg-ailz-dev-eus2-ai`.
Globally unique names (Foundry, Key Vault, Storage) add a 5-character suffix derived from the subscription.

## 5. Models

Edit `models` in the parameters file:

| Field | Example | Notes |
|---|---|---|
| `primary` | `gpt-5-mini`, `GlobalStandard`, 50 | Behind the `chat` alias, priority 0 |
| `failover` | `gpt-5-mini`, `DataZoneStandard`, 50 | Priority 1. A different SKU uses a separate quota pool |
| `embeddings` | `text-embedding-3-large`, `GlobalStandard`, 50 | Behind the `embeddings` alias |

`capacity` is in thousands of tokens per minute and must fit your quota (`az cognitiveservices usage list -l <region>`).

## 6. Governance

Edit `governance` in the parameters file:

| Setting | Dev default | Meaning |
|---|---|---|
| `tokensPerMinutePerCaller` | 20,000 | Each backend model, and gateway-wide |
| `tokensPerDayPerCaller` | 1,000,000 | Each alias |
| `requestsPerMinutePerCaller` | 120 | Gateway-wide, models and MCP servers |
| `mcpCallsPerMinutePerCaller` | 30 | Each MCP server |
| `costPerCallerPerDay` | `'5'` | US dollars on the `chat` alias |
| `gatewayCostPerCallerPerDay` | `'10'` | US dollars across all models |
| `subscriptionMonthlyBudget` | 1,500 | Azure budget with email alerts |
| `contentSafetySeverity` | `Medium` | `Low` is strictest |
| `allowedClientCidrs` | `[]` | Gateway IP filter; empty turns it off |

## 7. Optional components

Edit `features` in the parameters file:

| Flag | Dev | Prod | What it adds |
|---|---|---|---|
| `jumpbox` | on | off | Windows VM in `snet-jumpbox` (`$env:JUMPBOX_VM_SIZE` to change size) |
| `gatewayConnection` | on | off | Foundry project connection to the gateway (Emerging) |
| `testAliases` | on | **off** | Tiny-limit aliases used by the smoke tests. Never in production |
| `containerRegistry` | off | on | Premium ACR with a private endpoint |
| `containerAppsEnvironment` | off | on | Internal Container Apps environment in `snet-apps` |
| `appConfiguration` | off | off | App Configuration store with the landing zone endpoints |
| `gatewayInboundPrivateEndpoint` | off | off | Needs Microsoft approval of `AllowPrivateEndpoints` |

## 8. MCP servers and tags

| Setting | Where |
|---|---|
| MCP servers, allowed and blocked tools | `mcpServers` (default in `infra/main.bicep`; override in the parameters file) |
| Tags on every resource | `tags` in the parameters file |

## Checklist for a new customer environment

1. Copy `params/dev.bicepparam` to `params/<env>.bicepparam` and set `environmentName`, `location`, `models`,
   `governance`, `features` and `tags`.
2. Choose the spoke range and set `SPOKE_ADDRESS_SPACE`, or `spokeAddressSpace` in the file.
3. **Hub:** either add the spoke range and its jumpbox /27 to `bootstrap/hub.bicepparam` and run `02-Deploy-Hub.ps1`,
   or set the four `HUB_*` variables for your own hub and check its firewall rules (above).
4. Set `HUB_SUBSCRIPTION_ID`, `RUNTIME_ACCESS_GROUP_ID`, `BUDGET_CONTACT_EMAILS` and the jumpbox credentials.
5. Preview: `./scripts/Deploy-LandingZone.ps1 -Environment <env> -SubscriptionId <id> -WhatIf`.
6. Deploy with `-PostDeployment`, then run `./scripts/Invoke-SmokeTest.ps1 -DeploymentName ailz-<env>`.

`Deploy-LandingZone.ps1` accepts `-Environment dev`, `test` or `prod`. For another name, add it to the `ValidateSet`
in the script and to `environmentName`'s `@allowed` list in `infra/main.bicep`.
