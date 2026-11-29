# 0. Architecture

The landing zone has four building blocks. You choose how each one is deployed in `config/landing-zone.yaml`.

| Building block | What it is | Your choices |
|---|---|---|
| **Hub** | Connectivity: VNet, Azure Firewall (egress control), Azure Bastion, the `privatelink.*` DNS zones | `new` (we deploy it), `existing` (yours), `none` (each environment is standalone) |
| **AI Gateway** | One entry point for every model and MCP tool: identity, limits, budgets, routing, failover, content safety, telemetry | `hub` (shared, in the hub VNet; default), `dedicated` (shared, own VNet and subscription), `perEnvironment` (one per spoke) |
| **Environments** | dev, test, prod. Each has its own spoke, its own Foundry for **models**, its own Foundry for **agents**, and its own data services | Per environment: subscription, region, `new` or `existing` spoke, names, models, limits, features |
| **Monitoring** | One Log Analytics workspace, Application Insights for the gateway and each environment, workbooks, alerts | New or existing workspace, alert emails |

## Two Foundry accounts per environment

| Account | Holds | Who can call it |
|---|---|---|
| `aif-<workload>-<env>-<region>-models-<id>` | Model deployments (primary, failover, embeddings) | **Only the AI Gateway**, with its managed identity, through a private endpoint. Key auth and public access are off |
| `aif-<workload>-<env>-<region>-agents-<id>` | Project `agents`, Agent Service (Cosmos DB, AI Search, Storage), **no model deployments** | App teams. Their agents pick models through the project's **gateway connection** |

Because the agents account has no models of its own, every model call from an agent goes through the gateway: limits,
budgets, failover and telemetry always apply. Dev and prod never share a Foundry account.

## Placement 1: AI Gateway in the hub (default)

```mermaid
flowchart LR
  subgraph CONN["Connectivity subscription"]
    subgraph HUB["Hub VNet"]
      FW[Azure Firewall]
      BAS[Bastion]
      GW["AI Gateway<br/>snet-aigw"]
      DNS[(privatelink zones)]
    end
  end
  subgraph DEV["Dev spoke"]
    DM["Foundry models (dev)"]
    DA["Foundry agents (dev)<br/>project + Agent Service"]
  end
  subgraph PROD["Prod spoke"]
    PM["Foundry models (prod)"]
    PA["Foundry agents (prod)"]
  end
  DA -- "chat-dev" --> GW
  PA -- "chat-prod" --> GW
  GW -- "provider foundry-dev" --> DM
  GW -- "provider foundry-prod" --> PM
  HUB <--> DEV
  HUB <--> PROD
```

One gateway serves every environment. Each environment adds to it:

| On the shared gateway | Dev | Prod |
|---|---|---|
| Model provider | `foundry-dev` → dev models account | `foundry-prod` → prod models account |
| Aliases | `chat-dev`, `embeddings-dev` (+ test aliases) | `chat-prod`, `embeddings-prod` |
| Who may call them | Dev's runtime principals and dev's agents project, **on dev aliases only** | Prod's principals and project, **on prod aliases only** |

The AI Gateway has a single workspace, so environments are separated by aliases and by role assignments scoped to each
alias. The smoke tests prove it: a dev caller gets `403` on `chat-prod`.

## Placement 2: dedicated AI Gateway

Same as placement 1, but the gateway lives in its own subscription and VNet (`snet-aigw` and `snet-pe`), peered to the
hub. Its traffic to each environment's private endpoints goes through the hub firewall (rule
`aigw-to-spoke-private-endpoints`). Choose it when an AI platform team should own the gateway separately from the
network team.

## Placement 3: AI Gateway per environment

Each spoke has its own gateway in `snet-aigw`, with plain aliases `chat` and `embeddings`. Strongest isolation, at the
cost of one gateway, set of policies and telemetry per environment.

## Network layout

**Hub** (new, default `10.0.0.0/22`):

| Subnet | Range | Purpose |
|---|---|---|
| `AzureFirewallSubnet` | 1st /26 (`10.0.0.0/26`) | Firewall, always at `.4` (`10.0.0.4`) |
| `AzureFirewallManagementSubnet` | 2nd /26 | Basic firewall management |
| `AzureBastionSubnet` | 3rd /26 | Bastion |
| `snet-aigw` | 2nd /24 (`10.0.1.0/24`) | AI Gateway private routing (placement `hub`) |

**Spoke** (new, one /21 per environment, for example dev `10.10.0.0/21`, prod `10.11.0.0/21`):

| Subnet | Range | Purpose |
|---|---|---|
| `snet-agent` | 1st /24 | Agent Service network injection (delegated to `Microsoft.App/environments`) |
| `snet-aigw` | 2nd /24 | AI Gateway (placement `perEnvironment` only; reserved otherwise) |
| `snet-pe` | 3rd /24 | Private endpoints (Foundry ×2, Cosmos DB, AI Search, Storage, Key Vault) |
| `snet-apps` | 4th /24 | Container Apps environment (optional) |
| `snet-jumpbox` | `.4.192/27` | Jumpbox (optional) |

Every workload subnet routes `0.0.0.0/0` to the hub firewall. The firewall allows Azure service tags on 443, the
gateway's token-limit store (TCP 6380), an FQDN allow list, portal browsing **from the jumpbox subnet only**, and the
jumpbox reaching every spoke.

## Deployment layers

`scripts/Deploy-LandingZone.ps1` deploys in this order. Each layer is a Bicep file under `infra/layers/`.

| # | Layer | Bicep | Deployed when |
|---|---|---|---|
| 1 | Monitoring | `monitoring.bicep` | Always, first |
| 2 | Connectivity | `connectivity.bicep` | `hub.mode: new` |
| 3 | AI platform | `ai-platform.bicep` | Placement `hub` or `dedicated` |
| 4 | Environment | `environment.bicep` | Once per enabled environment |
| 5 | Insights | `insights.bicep` | Always, last (workbooks, alerts) |
| 6 | Post-deployment | `scripts/Invoke-PostDeployment.ps1` | Each gateway: baseline policies, OpenTelemetry |

Deployment names: `<workload>-monitoring`, `-connectivity`, `-platform`, `-env-<name>`, `-insights`.

## Security summary

| Control | How |
|---|---|
| No keys | Foundry key auth off; callers use Microsoft Entra tokens; roles instead of secrets |
| Private data plane | Every PaaS service has public access off and a private endpoint |
| Single model entry point | Agents account has no models; models account accepts only the gateway's identity |
| Environment separation | Separate Foundry per environment; alias-scoped roles on a shared gateway |
| Egress control | All subnets route to the hub firewall with an allow list |
| Governance | Token, request and dollar limits per caller; gateway-wide baseline; Azure budgets per environment |
| Safety | Foundry content filter on every deployment; gateway content safety policies |
| Audit | Diagnostics to Log Analytics; gateway OpenTelemetry with caller identity |
