# 1. Configure

Everything about your landing zone is described in **one file**: `config/landing-zone.yaml`. You can create it with the
wizard, or copy the commented template and edit it.

## Option A: the wizard

```powershell
az login --tenant <tenant-id>
./scripts/New-LandingZoneConfig.ps1
```

The wizard asks, in this order (press Enter to accept the default in brackets):

| Section | Questions |
|---|---|
| General | Tenant, workload short name (used in every resource name), tags |
| 1. Hub | Do you have a hub? `existing` → its VNet ID, firewall IP, DNS zone resource group. `new` → subscription, region, names, address space, firewall and Bastion SKU. `none` |
| 2. AI Gateway | Placement: `hub`, `dedicated` (subscription, new or existing VNet) or `perEnvironment`; gateway-wide limits |
| 3. Monitoring | Alert emails, existing Log Analytics workspace (optional), retention |
| 4. Environments | For dev, test and prod: needed? subscription, region, `new` spoke (name, address space) or `existing` spoke (VNet ID, existing subnet IDs or new subnet ranges), Foundry names, model capacity, limits, budget, who gets access, optional features |

It writes `config/landing-zone.yaml`. Review it before deploying.

## Option B: edit the template

```powershell
Copy-Item config/landing-zone.example.yaml config/landing-zone.yaml
code config/landing-zone.yaml
```

With the VS Code **YAML** extension, `config/landing-zone.schema.json` gives you autocomplete, the allowed values of
every choice, and red underlines for mistakes.

Ready-made starting points in `config/examples/`:

| File | Scenario |
|---|---|
| `existing-hub.yaml` | Your hub; shared gateway in a new subnet of your hub; dev and prod in new spokes |
| `existing-spoke.yaml` | Your hub; dev in your existing spoke VNet (we add only the subnets you ask for) |
| `dedicated-gateway.yaml` | New hub; shared gateway in its own VNet and subscription |
| `per-environment-gateway.yaml` | New hub; a gateway in each environment's spoke |

## Rules that apply to every value

| Rule | Example |
|---|---|
| `auto` (or empty) generates a name `<type>-<workload>-<env>-<region>` | `vnetName: auto` → `vnet-ailz-dev-eus2` |
| `${env:NAME}` reads an environment variable, so you can keep IDs out of Git | `subscriptionId: ${env:AILZ_CORP_SUBSCRIPTION_ID}` |
| Secrets are never in the file | The jumpbox password is prompted for (or read from `$env:AILZ_JUMPBOX_PASSWORD`) |
| Globally unique names get a 5-character suffix | `aif-ailz-dev-eus2-models-qmegi` |

## Section by section

### Hub

| `hub.mode` | You provide | We deploy |
|---|---|---|
| `new` | Subscription, region, address space (/22+), firewall and Bastion SKU | VNet, Azure Firewall with the landing zone rules, Bastion, 9 private DNS zones, the gateway subnet (placement `hub`) |
| `existing` | VNet ID, its address space, firewall private IP, DNS zone resource group | Only: peerings, DNS zone links, and (placement `hub`) the gateway subnet in your hub. **Your firewall must allow the rules in [Pre-check](03-precheck.md#existing-hub-firewall-rules)** |
| `none` | Nothing | Each environment gets its own firewall, Bastion and DNS zones. Gateway placement must be `perEnvironment` |

### AI Gateway

| `aiGateway.placement` | You provide | Notes |
|---|---|---|
| `hub` (default) | Gateway subnet: `auto` for a new hub, a free /24 for an existing hub | The gateway lives in the hub subscription |
| `dedicated` | Subscription, region, `new` VNet (/23) or `existing` VNet + free /24 | Peered to the hub, routed through the hub firewall |
| `perEnvironment` | Nothing extra | Uses each spoke's `snet-aigw` |

`baseline` sets gateway-wide limits for every caller; `mcpServers` lists the MCP servers to federate.

### Environments

Add or remove environments by setting `enabled`. For each:

| Setting | Meaning |
|---|---|
| `subscriptionId`, `region` | Where the environment is deployed. Several environments can share a subscription |
| `spoke.mode: new` + `addressSpace` | A /21; subnets are carved from it (see [Architecture](00-architecture.md#network-layout)) |
| `spoke.mode: existing` | `vnetId`; for each subnet (`agent`, `privateEndpoints`, `jumpbox`, and `gateway` for perEnvironment) give an existing `id` **or** an `addressPrefix` to create. `peerToHub` and `linkPrivateDnsZones` control what we change in your network |
| `foundry` | Account names (or `auto`), project name, the three models with capacity |
| `data` | AI Search SKU and region (use another region when the main one is out of Search capacity) |
| `governance` | Per caller: tokens per minute, tokens per day, dollars per day; the environment's monthly Azure budget |
| `access.runtimePrincipals` | Users or groups that may call this environment's models and MCP tools and build agents in its project |
| `features` | `jumpbox`, `gatewayConnection` (prompt agents use gateway models), `testAliases` (dev only), `containerRegistry`, `containerAppsEnvironment` |

Next: [Prerequisites](02-prerequisites.md).
