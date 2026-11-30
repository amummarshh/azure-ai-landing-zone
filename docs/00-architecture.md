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
alias. The smoke tests prove it: each environment's agents project and workload identity hold roles only on that
environment's aliases.

### Placement 1: network architecture

```mermaid
flowchart TB
  subgraph CONN["Connectivity subscription"]
    subgraph HUBV["Hub VNet 10.0.0.0/22"]
      subgraph S_FW["AzureFirewallSubnet 10.0.0.0/26"]
        FW["Azure Firewall<br/>10.0.0.4"]
      end
      subgraph S_BAS["AzureBastionSubnet 10.0.0.128/26"]
        BAS["Azure Bastion"]
      end
      subgraph S_GW["snet-aigw 10.0.1.0/24<br/>delegated, private routing"]
        GW["AI Gateway (shared)<br/>chat-dev / chat-prod"]
      end
    end
    DNS[("Private DNS zones<br/>privatelink.*")]
  end

  subgraph LZ["Landing zone subscription"]
    subgraph DEVV["Dev spoke VNet 10.10.0.0/21"]
      subgraph D_AG["snet-agent 10.10.0.0/24"]
        D_AS["Agent Service<br/>network injection"]
      end
      subgraph D_PE["snet-pe 10.10.2.0/24"]
        D_PEM["PE Foundry models dev"]
        D_PEA["PE Foundry agents dev"]
        D_PED["PE Cosmos DB, AI Search,<br/>Storage, Key Vault"]
      end
      subgraph D_JB["snet-jumpbox 10.10.4.192/27"]
        JB["Jumpbox"]
      end
    end
    subgraph PRODV["Prod spoke VNet 10.11.0.0/21"]
      subgraph P_AG["snet-agent 10.11.0.0/24"]
        P_AS["Agent Service<br/>network injection"]
      end
      subgraph P_PE["snet-pe 10.11.2.0/24"]
        P_PEM["PE Foundry models prod"]
        P_PEA["PE Foundry agents prod"]
        P_PED["PE Cosmos DB, AI Search,<br/>Storage, Key Vault"]
      end
      P_NOJB["No jumpbox in prod<br/>features.jumpbox: false"]
    end
  end

  HUBV <-->|peering| DEVV
  HUBV <-->|peering| PRODV
  DNS -.-|linked to hub and spokes| HUBV

  D_AS -- "1 chat-dev, Entra token" --> FW
  P_AS -- "1 chat-prod, Entra token" --> FW
  FW -- "1" --> GW
  GW -- "2 private routing" --> D_PEM
  GW -- "2 private routing" --> P_PEM
  GW -- "3 token counters TCP 6380,<br/>MCP backends" --> FW
  D_AS -- "4 threads, vectors, files" --> D_PED
  P_AS -- "4 threads, vectors, files" --> P_PED
  BAS -- "5 RDP" --> JB
  JB -- "5 Foundry portal data" --> D_PEA
  JB -- "5 via hub firewall,<br/>rule jumpbox-to-spokes" --> P_PEA
```

| # | Flow | Path |
|---|---|---|
| 1 | Agent or app calls a model | Agent Service (`snet-agent`) → hub firewall → AI Gateway endpoint, with the project's Entra token and the environment's alias |
| 2 | Gateway calls the environment's model | `snet-aigw` → peering → private endpoint of that environment's **models** Foundry. Dev aliases reach only dev's account, prod aliases only prod's |
| 3 | Gateway egress | `snet-aigw` → hub firewall: token-limit counters (TCP 6380), identity, MCP backends such as Microsoft Learn |
| 4 | Agent state | In each environment: Agent Service → private endpoints of its own Cosmos DB, AI Search and Storage in the same spoke |
| 5 | Engineers | Bastion (hub) → jumpbox (dev) → dev private endpoints directly, and prod private endpoints through the hub firewall (rule `jumpbox-to-spokes`). Prod has no jumpbox of its own (`features.jumpbox: false`); turn it on to give prod one. Portal traffic goes out through the firewall |

## Placement 2: dedicated AI Gateway

Same as placement 1, but the gateway lives in its own subscription and VNet (`snet-aigw` and `snet-pe`), peered to the
hub. Its traffic to each environment's private endpoints goes through the hub firewall (rule
`aigw-to-spoke-private-endpoints`). Choose it when an AI platform team should own the gateway separately from the
network team.

```mermaid
flowchart TB
  subgraph CONN["Connectivity subscription"]
    subgraph HUBV["Hub VNet 10.0.0.0/22"]
      subgraph S_FW["AzureFirewallSubnet 10.0.0.0/26"]
        FW["Azure Firewall<br/>10.0.0.4"]
      end
      subgraph S_BAS["AzureBastionSubnet 10.0.0.128/26"]
        BAS["Azure Bastion"]
      end
    end
    DNS[("Private DNS zones<br/>privatelink.*")]
  end

  subgraph AIP["AI platform subscription"]
    subgraph GWV["AI Gateway VNet 10.5.0.0/23"]
      subgraph G_GW["snet-aigw 10.5.0.0/24<br/>delegated, private routing"]
        GW["AI Gateway (shared)<br/>chat-dev / chat-prod"]
      end
      subgraph G_PE["snet-pe 10.5.1.0/24"]
        G_PEG["PE AI Gateway inbound<br/>(optional, preview)"]
      end
    end
  end

  subgraph LZ["Landing zone subscription"]
    subgraph DEVV["Dev spoke VNet 10.10.0.0/21"]
      subgraph D_AG["snet-agent 10.10.0.0/24"]
        D_AS["Agent Service"]
      end
      subgraph D_PE["snet-pe 10.10.2.0/24"]
        D_PEM["PE Foundry models dev"]
        D_PED["PE agents, Cosmos DB,<br/>AI Search, Storage, Key Vault"]
      end
    end
    subgraph PRODV["Prod spoke VNet 10.11.0.0/21"]
      subgraph P_AG["snet-agent 10.11.0.0/24"]
        P_AS["Agent Service"]
      end
      subgraph P_PE["snet-pe 10.11.2.0/24"]
        P_PEM["PE Foundry models prod"]
        P_PED["PE agents, Cosmos DB,<br/>AI Search, Storage, Key Vault"]
      end
    end
  end

  HUBV <-->|peering| GWV
  HUBV <-->|peering| DEVV
  HUBV <-->|peering| PRODV
  DNS -.-|linked to hub, gateway VNet and spokes| HUBV

  D_AS -- "1 chat-dev" --> FW
  P_AS -- "1 chat-prod" --> FW
  FW -- "1" --> GW
  GW -- "2 via hub firewall" --> FW
  FW -- "2 aigw-to-spoke-private-endpoints" --> D_PEM
  FW -- "2" --> P_PEM
  D_AS -- "3 agent state" --> D_PED
```

| # | Flow | Path |
|---|---|---|
| 1 | Agent or app calls a model | Spoke → hub firewall → AI Gateway endpoint |
| 2 | Gateway calls the environment's model | `snet-aigw` (route 0.0.0.0/0 to the firewall) → hub firewall → peering → models private endpoint in the spoke. The gateway VNet and the spokes are not peered to each other; the firewall is the only path |
| 3 | Agent state | Agent Service → private endpoints in the same spoke |

## Placement 3: AI Gateway per environment

Each spoke has its own gateway in `snet-aigw`, with plain aliases `chat` and `embeddings`. Strongest isolation, at the
cost of one gateway, set of policies and telemetry per environment.

```mermaid
flowchart TB
  subgraph CONN["Connectivity subscription"]
    subgraph HUBV["Hub VNet 10.0.0.0/22"]
      subgraph S_FW["AzureFirewallSubnet 10.0.0.0/26"]
        FW["Azure Firewall<br/>10.0.0.4"]
      end
      subgraph S_BAS["AzureBastionSubnet 10.0.0.128/26"]
        BAS["Azure Bastion"]
      end
    end
    DNS[("Private DNS zones<br/>privatelink.*")]
  end

  subgraph LZ["Landing zone subscription"]
    subgraph DEVV["Dev spoke VNet 10.10.0.0/21"]
      subgraph D_AG["snet-agent 10.10.0.0/24"]
        D_AS["Agent Service"]
      end
      subgraph D_GW["snet-aigw 10.10.1.0/24<br/>delegated, private routing"]
        D_GWN["AI Gateway dev<br/>chat / embeddings"]
      end
      subgraph D_PE["snet-pe 10.10.2.0/24"]
        D_PEM["PE Foundry models dev"]
        D_PED["PE agents, Cosmos DB,<br/>AI Search, Storage, Key Vault"]
      end
    end
    subgraph PRODV["Prod spoke VNet 10.11.0.0/21"]
      subgraph P_AG["snet-agent 10.11.0.0/24"]
        P_AS["Agent Service"]
      end
      subgraph P_GW["snet-aigw 10.11.1.0/24<br/>delegated, private routing"]
        P_GWN["AI Gateway prod<br/>chat / embeddings"]
      end
      subgraph P_PE["snet-pe 10.11.2.0/24"]
        P_PEM["PE Foundry models prod"]
        P_PED["PE agents, Cosmos DB,<br/>AI Search, Storage, Key Vault"]
      end
    end
  end

  HUBV <-->|peering| DEVV
  HUBV <-->|peering| PRODV
  DNS -.-|linked to hub and spokes| HUBV

  D_AS -- "1 chat" --> FW
  FW -- "1" --> D_GWN
  D_GWN -- "2 inside the spoke" --> D_PEM
  P_AS -- "1 chat" --> FW
  FW -- "1" --> P_GWN
  P_GWN -- "2 inside the spoke" --> P_PEM
  D_GWN -- "3 egress" --> FW
  P_GWN -- "3 egress" --> FW
```

| # | Flow | Path |
|---|---|---|
| 1 | Agent or app calls a model | Spoke → hub firewall → that environment's own AI Gateway endpoint (alias `chat`) |
| 2 | Gateway calls the model | Spoke `snet-aigw` → models private endpoint in the **same** spoke; never leaves the VNet |
| 3 | Gateway egress | `snet-aigw` → hub firewall: token counters (TCP 6380), identity, MCP backends |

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
