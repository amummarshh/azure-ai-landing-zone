# 0. Architecture

The landing zone has four building blocks. You choose how each one is deployed in the landing zone's configuration,
`deployments/<name>/landing-zone.yaml` (see [Deployments](#deployments-one-folder-per-landing-zone)).

| Building block | What it is | Your choices |
|---|---|---|
| **Hub** | Connectivity: VNet, Azure Firewall (egress control), Azure Bastion, the `privatelink.*` DNS zones | `new` (we deploy it), `existing` (yours), `none` (each environment is standalone) |
| **AI Gateway** | One entry point for every model and MCP tool: identity, limits, budgets, routing, failover, content safety, telemetry | `hub` (shared, in the hub VNet; default), `dedicated` (shared, own VNet and subscription), `perEnvironment` (one per spoke) |
| **Environments** | dev, test, prod. Each has its own spoke, its own Foundry for **models**, its own Foundry for **agents**, and its own data services | Per environment: subscription, region, `new` or `existing` spoke, names, models, limits, features |
| **Monitoring** | One Log Analytics workspace, Application Insights for the gateway and each environment, workbooks, alerts | New or existing workspace, alert emails |

## Watch: the AI Landing Zone in 34 slides

An animated presentation of this landing zone: what a landing zone is, what an AI landing zone adds, this
architecture, how a request flows, security and governance, and how to operate it. About 8.5 minutes at normal
speed (15 seconds per slide).

It plays below: all 34 slides, 15 seconds each, the slide number in the bottom-right corner. GitHub shows it like
an image, so it has no controls; for pause, speed and chapters, open the full slideshow.

[![Azure AI Landing Zone slideshow: all 34 slides](media/ai-landing-zone-slides-preview.svg)](slides/ai-landing-zone-explained.html)

**▶ Open the full slideshow, with speed control:**

- **From the repository:** download [`docs/slides/ai-landing-zone-explained.html`](slides/ai-landing-zone-explained.html)
  and open it in Edge or Chrome. It is one file and works offline. (GitHub shows the file's code, not the slideshow.)

Controls: **Play / Pause** (space), **Prev / Next** (← →), **speed 0.5× to 2×** (− and +), a **chapter** menu,
**full screen** (F). The bar under each slide shows the time left. `#slide-12` in the address opens a given slide.

| Chapter | Slides | Covers |
|---|---|---|
| 1. What is a landing zone? | 1–5 | The problem, Azure landing zones, platform vs workload landing zones, CAF guidance for AI |
| 2. What an AI landing zone adds | 6–9 | AI-specific needs, Agent and AI Gateway landing zones, why a gateway, the Azure AI Gateway resource |
| 3. Our architecture | 10–17 | Big picture, hub, spoke, two Foundry accounts, agent data, dev/prod isolation, the three placements, deployment layers |
| 4. How a request flows | 18–21 | Agent to gateway, the gateway's checks, private routing to the model, network today and next |
| 5. Security and governance | 22–27 | Keyless identity, zero trust network, content safety, limits, failover, MCP tools |
| 6. Operate | 28–32 | Observability, alerts and budgets, the configuration file, the five commands, the smoke tests |
| 7. Wrap-up | 33–34 | Clean removal, what you get |

## Two Foundry accounts per environment

| Account | Holds | Who can call it |
|---|---|---|
| `aif-<workload>-<env>-<region>-models-<id>` | Model deployments (primary, failover, embeddings) | **Only the AI Gateway**, with its managed identity, through a private endpoint. Key auth and public access are off |
| `aif-<workload>-<env>-<region>-ai-agents-<id>` | Project `agents`, Agent Service (Cosmos DB, AI Search, Storage), **no model deployments** | App teams. Their agents pick models through the project's **gateway connection** |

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
| Aliases | `chat-dev`, `embeddings-dev` (+ test aliases, + `chat-auto-dev` with automatic model selection) | `chat-prod`, `embeddings-prod` (+ test aliases, + `chat-auto-prod` with automatic model selection) |
| Who may call them | Dev's runtime principals and dev's agents project, **on dev aliases only** | Prod's principals and project, **on prod aliases only** |

The AI Gateway has a single workspace, so environments are separated by aliases and by role assignments scoped to each
alias. The smoke tests prove it: each environment's agents project and workload identity hold roles only on that
environment's aliases.

### Placement 1: network architecture

Arrows show the direction in which each connection starts; responses return the same way. The AI Gateway's inbound endpoint is public and protected by Microsoft Entra ID (its inbound private endpoint needs Microsoft's approval); its subnet `snet-aigw` carries only the gateway's outbound calls.

**Animated: one request from start to end.** The animation is the network diagram below (same boxes, labels and numbered flows), with a dev prompt agent asking the `chat-dev` alias a question. The dot moves
hop by hop (teal: request, blue: response, orange: the gateway's side traffic), the active component is outlined, and
the panel at the bottom explains each hop. Captions name the diagram's flow at each step. About 75 seconds, then it repeats.

![Placement 1: a request from the agent to Foundry and back, hop by hop](media/placement1-request-flow.svg)

| Hop | What happens |
|---|---|
| 1 | Agent (`snet-agent`) → hub firewall, by the route `0.0.0.0/0 → 10.0.0.4` over the peering |
| 2 | Firewall → AI Gateway public endpoint (rule `*.ai.gateway.azure.com`, source becomes the firewall's public IP) |
| 3 | Gateway checks: Entra token, role on `chat-dev`, token, request and cost limits |
| 3b | The gateway's own side traffic (token counters on TCP 6380, identity, MCP) leaves `snet-aigw` through the firewall |
| 4 | Gateway outbound from `snet-aigw` in the hub |
| 5 | Straight over the hub–dev peering (more specific than `0.0.0.0/0`), **not** through the firewall, to the private endpoint |
| 6 | Private Link to Foundry for models (dev); the answer then returns the same way (7–9) |

The same diagram, static (Mermaid source):

```mermaid
flowchart TB
  GWE["AI Gateway endpoint<br/>*.ai.gateway.azure.com<br/>public, Microsoft Entra ID"]
  subgraph HUBV["Hub VNet 10.0.0.0/22 · connectivity subscription"]
    FW["Azure Firewall 10.0.0.4<br/>AzureFirewallSubnet 10.0.0.0/26"]
    GW["AI Gateway outbound, shared<br/>snet-aigw 10.0.1.0/24"]
    BAS["Azure Bastion<br/>AzureBastionSubnet 10.0.0.128/26"]
    DNS[("Private DNS zones<br/>privatelink.*")]
  end

  subgraph DEVV["Dev spoke VNet 10.10.0.0/21 · landing zone subscription"]
    D_AS["Agent Service<br/>snet-agent 10.10.0.0/24"]
    D_PEM["PE Foundry models dev<br/>snet-pe 10.10.2.0/24"]
    D_PE["PE Foundry agents, Cosmos DB,<br/>AI Search, Storage, Key Vault<br/>snet-pe 10.10.2.0/24"]
    JB["Jumpbox<br/>snet-jumpbox 10.10.4.192/27"]
  end

  subgraph PRODV["Prod spoke VNet 10.11.0.0/21 · landing zone subscription"]
    P_AS["Agent Service<br/>snet-agent 10.11.0.0/24"]
    P_PEM["PE Foundry models prod<br/>snet-pe 10.11.2.0/24"]
    P_PE["PE Foundry agents, Cosmos DB,<br/>AI Search, Storage, Key Vault<br/>snet-pe 10.11.2.0/24"]
    P_NOJB["No jumpbox<br/>features.jumpbox: false"]
  end

  HUBV <-->|peering| DEVV
  HUBV <-->|peering| PRODV
  GWE -.-|same gateway| GW
  D_AS -->|"1 chat-dev"| FW
  P_AS -->|"1 chat-prod"| FW
  FW -->|"1 Entra token"| GWE
  GW -->|"2 private routing"| D_PEM
  GW -->|"2 private routing"| P_PEM
  GW -->|"3 egress: TCP 6380, MCP"| FW
  D_AS -->|"4 agent state"| D_PE
  P_AS -->|"4 agent state"| P_PE
  BAS -->|"5 RDP"| JB
  JB -->|"5"| D_PE
  JB -->|"5 via hub firewall"| P_PE
```

| # | Flow | Path |
|---|---|---|
| 1 | Agent or app calls a model | Agent Service (`snet-agent`) → hub firewall → AI Gateway endpoint, with the project's Entra token and the environment's alias |
| 2 | Gateway calls the environment's model | `snet-aigw` → peering → private endpoint of that environment's **models** Foundry. Dev aliases reach only dev's account, prod aliases only prod's |
| 3 | Gateway egress | `snet-aigw` → hub firewall: token-limit counters (TCP 6380), identity, MCP backends such as Microsoft Learn |
| 4 | Agent state | In each environment: Agent Service → private endpoints of its own Cosmos DB, AI Search and Storage in the same spoke |
| 5 | Engineers | Bastion (hub) → jumpbox (dev) → dev private endpoints directly, and prod private endpoints through the hub firewall (rule `jumpbox-to-spokes`). Prod has no jumpbox of its own (`features.jumpbox: false`); turn it on to give prod one. Portal traffic goes out through the firewall |

### Placement 1: traffic flow in detail

```
Request:   Agent (snet-agent) → Firewall (hub) → Gateway public endpoint
           → Gateway outbound (snet-aigw, hub) → peering → Foundry private endpoint (snet-pe, dev spoke) → Foundry

Response:  Foundry → private endpoint → peering → Gateway outbound
           → Gateway public endpoint → Firewall → Agent
```

The gateway's call to Foundry, and Foundry's answer, never touch the firewall: they go hub → spoke over the peering.
Why the agent reaches the gateway through the firewall and its public endpoint is explained in
[How the AI Gateway connects to the network](#how-the-ai-gateway-connects-to-the-network).

A dev agent asks the `chat-dev` alias (placement 1). The response comes back on the same connections, so it passes the
firewall again; only the gateway's own call to Foundry never touches the firewall.

```mermaid
sequenceDiagram
    autonumber
    participant A as Agent Service<br/>snet-agent 10.10.0.0/24<br/>dev spoke
    participant FW as Azure Firewall 10.0.0.4<br/>AzureFirewallSubnet<br/>hub
    participant GI as AI Gateway inbound<br/>public endpoint<br/>Microsoft network
    participant GO as AI Gateway outbound<br/>snet-aigw 10.0.1.0/24<br/>hub
    participant PE as Private endpoint<br/>snet-pe 10.10.2.x<br/>dev spoke
    participant F as Foundry models dev
    A->>FW: HTTPS to the gateway host name (route 0.0.0.0/0 to 10.0.0.4, over peering)
    FW->>GI: allowed by rule *.ai.gateway.azure.com, source becomes the firewall public IP
    Note over GI: token and role check (dev project: chat-dev only), limits, content safety
    GI->>GO: gateway sends its backend call from its own subnet
    GO->>PE: private: hub to dev peering (10.10.0.0/21 is more specific than 0.0.0.0/0)
    PE->>F: Private Link
    F-->>PE: answer
    PE-->>GO: back over the peering
    GO-->>GI: answer to the gateway
    GI-->>FW: response to the firewall public IP
    FW-->>A: firewall maps it back to the agent connection
```

**Request**

| # | From | To | Subnet / route | Through the firewall? |
|---|---|---|---|---|
| 1 | Agent Service, `snet-agent` (dev spoke `10.10.0.0/24`) | The gateway host name, which DNS resolves to the gateway's **public IP** | `snet-agent` route table `0.0.0.0/0 → 10.0.0.4`, over the spoke–hub peering | → to the firewall |
| 2 | Azure Firewall, `AzureFirewallSubnet` (hub `10.0.0.4`) | AI Gateway inbound endpoint (public, Microsoft) | Rule allows `*.ai.gateway.azure.com`; the source becomes the firewall's public IP; Microsoft backbone | **Yes**: the call leaves the landing zone here |
| 3 | AI Gateway inbound | Gateway logic | Inside the Microsoft service, not in your subnets: token, role, limits, content safety | — |
| 4 | AI Gateway outbound, `snet-aigw` (hub `10.0.1.0/24`) | Dev models Foundry private endpoint, `snet-pe` (dev spoke `10.10.2.x`) | Hub–dev peering: `10.10.0.0/21` beats `0.0.0.0/0`, so it goes direct | **No**: private |
| 5 | Private endpoint | Foundry models (dev) | Azure Private Link | No |

**Response** (same connections, backwards)

| # | From | To | Through the firewall? |
|---|---|---|---|
| 6 | Foundry models (dev) | Private endpoint → peering → gateway outbound (`snet-aigw`) | No |
| 7 | AI Gateway inbound | The firewall's public IP (the source it saw in step 2) | **Yes** |
| 8 | Azure Firewall | Peering → `snet-agent` → Agent Service | **Yes**: the firewall tracks the connection from step 2 and translates it back |

**Side traffic of the gateway itself** (during step 3)

| From | To | Route | Through the firewall? |
|---|---|---|---|
| AI Gateway outbound, `snet-aigw` | Token-counter store (TCP 6380), identity endpoints, MCP servers | `snet-aigw` route table `0.0.0.0/0 → 10.0.0.4` | **Yes** |

### Architecture note

#### Reference: why the agent reaches the AI Gateway through its public endpoint today

It's documented in the AI Gateway labs, and confirmed by our own deployment.

| Source | What it says |
|---|---|
| **Lab 18, Private networking** (`labs/18-private-networking`), its networking table | The gateway's network has separate sides. **Private routing (outbound):** the gateway's calls leave through its delegated subnet (our `snet-aigw`). **Gateway private endpoint (inbound):** a **preview** that needs access approved for your subscription. **Public network access:** *Enabled* by default |
| Lab 18, "Inbound private endpoints" | Until access is granted, creating a private endpoint with group ID `Gateway` fails with `SubscriptionNotRegisteredForFeature ... Microsoft.Network/AllowPrivateEndpoints`. Registering the feature yourself doesn't skip the request; it stays *Pending* until Microsoft approves |
| Our pre-check on the deployment subscription | `AllowPrivateEndpoints` = **NotRegistered** |
| Our deployment | No inbound private endpoint was created (`aiGateway.inboundPrivateEndpoint: false`). The gateway host name resolves only to its public address, so callers, including the agent behind the firewall, can only reach that address |

So in Placement 1 as deployed today, agent → firewall → gateway uses the gateway's public endpoint because no private
endpoint exists. The firewall isn't choosing that path; it's the only address there is.

#### Can the traffic use the gateway's private endpoint, still through the firewall?

Yes. This is the standard Azure pattern for inspecting private endpoint traffic with Azure Firewall in a hub and spoke:
the firewall stays the inspection point for every call, and the gateway is reached only at its **private IP**, never
at its public endpoint. The gateway's inbound private endpoint itself is a **preview** in Azure (see the steps below).

```
Request:   Agent (snet-agent, spoke) → peering → Azure Firewall (hub) → Gateway private endpoint (private IP, hub)
           → Gateway → snet-aigw → peering → Foundry private endpoint → Foundry
Response:  the same way back, through the firewall
```

How the gateway's private endpoint works in Azure (from lab 18):

1. The customer opens a support request: **Service** *Azure AI Gateway*, **Summary** *Enable private endpoints for
   Azure AI Gateway*. Microsoft then approves `AllowPrivateEndpoints` for the subscription.
2. A private endpoint is created with group ID **`Gateway`**. The gateway approves it automatically.
3. A private DNS zone named after the gateway's host, for example **`privatelink.eastus2-01.ai.gateway.azure.com`**,
   gets the endpoint's record. The lab warns that the zone named in the product docs (`privatelink.azure-api.net`) never
   receives the record, so use the zone the gateway itself reports.
4. Once every caller uses the private path, the gateway's **public network access can be set to Disabled**: the public
   endpoint then returns 403.

What the firewall-inspected design needs:

| # | Requirement | Why |
|---|---|---|
| 1 | **Microsoft approval** of `AllowPrivateEndpoints` | There is no gateway private endpoint without it |
| 2 | The **gateway private endpoint in the hub**, in its own subnet (for example `snet-pe-hub`), not in each spoke | It must sit on the far side of the firewall. In a spoke, the agent would reach it locally and never touch the firewall |
| 3 | A **specific route on each spoke subnet** (agent, apps, jumpbox): the hub private endpoint subnet → next hop **firewall** | The spoke's default route (`0.0.0.0/0 → firewall`) doesn't catch this traffic: the hub's own range is a more specific route learned from the peering, so without this route the traffic goes straight over the peering and **skips the firewall** |
| 4 | **Private endpoint network policies for route tables** on the hub endpoint subnet (`privateEndpointNetworkPolicies: RouteTableEnabled`) | Private endpoints add a /32 route that would otherwise override the route in row 3 |
| 5 | A **firewall application rule** (FQDN-based) allowing the gateway's host name on 443 from the spokes | Application rules always translate the source address (SNAT), so the answer returns to the firewall instead of going straight back to the agent, which the firewall would drop as asymmetric |
| 6 | The **firewall resolves the gateway's host name to the private IP**: the gateway's private DNS zone linked to the hub, and **DNS proxy** on the firewall | The firewall evaluates FQDN rules with its own DNS lookup |
| 7 | Optional: **public network access off** on the gateway | Once everything uses the private path, the public endpoint is closed to everyone |

Compared with today:

| | Today | With the gateway private endpoint through the firewall |
|---|---|---|
| Agent → gateway | Agent → firewall → **gateway public endpoint** | Agent → firewall → **gateway private endpoint** |
| Firewall inspection | ✅ | ✅ (kept) |
| Traffic leaves the private network | Yes, between the firewall and the gateway | **No** |
| Gateway → Foundry | Private (`snet-aigw` → peering → Foundry private endpoint) | Same |
| Gateway side traffic (token counters, identity, MCP) | Through the firewall | Same |

Trade-offs:

- **The firewall is part of every model call.** Size it for that: Standard or Premium in production, not Basic.
  Firewall cost grows with the traffic it processes.
- **One more hop of latency**, small compared with a model's response time.
- **Testable only after Microsoft approves private endpoints** for the subscription.

#### Status in this landing zone's templates

| Piece | Status |
|---|---|
| The gateway module can create the inbound private endpoint and its DNS zone | ✅ Written (`infra/modules/gateway-private-endpoint.bicep`). Gateways in the same region share the zone name, so a second gateway passes the first one's zone (`existingZoneId`) |
| Config switch `aiGateway.inboundPrivateEndpoint` | ✅ Exists (on/off) |
| **Wired into the deployment layers** | ❌ **Not yet.** The AI platform layer and the per-environment gateway don't pass the switch through, so the pre-check reports an error when it is set to true, for every placement |
| Hub private endpoint subnet, spoke routes, network policies, firewall application rule and DNS proxy (rows 2 to 6 above) | ❌ Not yet |
| Tested end to end | ❌ Not possible until Microsoft approves the feature for the subscription |

#### Planned for Placement 1

- A config value for the inbound path, for example `aiGateway.inboundPrivateEndpoint: hubViaFirewall`, that builds
  rows 2 to 7 above: the hub private endpoint subnet and the gateway private endpoint in it, the gateway's private DNS
  zone linked to the hub and every spoke, the route on each spoke subnet to the firewall, route table network policies
  on the endpoint subnet, the firewall application rule and DNS proxy, and optionally public network access off.
- The pre-check verifies that `AllowPrivateEndpoints` is **Registered** before the value is allowed, and warns when the
  firewall SKU is Basic.
- Smoke tests confirm that the gateway host name resolves to the private IP from the spokes and that calls still pass
  the firewall (firewall logs).

One caution: also confirm that **Agent Service with network injection uses the private DNS zones and routes of its
spoke** when it calls the gateway. That's expected, but only testable after approval.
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
        GW["AI Gateway outbound, shared<br/>chat-dev / chat-prod"]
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

  GWE["AI Gateway endpoint<br/>*.ai.gateway.azure.com<br/>public, Microsoft Entra ID"]
  GWE -.-|same gateway| GW
  D_AS -- "1 chat-dev" --> FW
  P_AS -- "1 chat-prod" --> FW
  FW -- "1 Entra token" --> GWE
  GW -- "2 via hub firewall" --> FW
  FW -- "2 aigw-to-spoke-private-endpoints" --> D_PEM
  FW -- "2" --> P_PEM
  D_AS -- "3 agent state" --> D_PED
```

| # | Flow | Path |
|---|---|---|
| 1 | Agent or app calls a model | Spoke → hub firewall → AI Gateway public endpoint (Entra ID) |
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
        D_GWN["AI Gateway dev, outbound<br/>chat / embeddings"]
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
        P_GWN["AI Gateway prod, outbound<br/>chat / embeddings"]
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

  D_GWE["AI Gateway dev endpoint<br/>public, Microsoft Entra ID"]
  P_GWE["AI Gateway prod endpoint<br/>public, Microsoft Entra ID"]
  D_GWE -.-|same gateway| D_GWN
  P_GWE -.-|same gateway| P_GWN
  D_AS -- "1 chat" --> FW
  FW -- "1" --> D_GWE
  D_GWN -- "2 inside the spoke" --> D_PEM
  P_AS -- "1 chat" --> FW
  FW -- "1" --> P_GWE
  P_GWN -- "2 inside the spoke" --> P_PEM
  D_GWN -- "3 egress" --> FW
  P_GWN -- "3 egress" --> FW
```

| # | Flow | Path |
|---|---|---|
| 1 | Agent or app calls a model | Spoke → hub firewall → that environment's own AI Gateway public endpoint (alias `chat`) |
| 2 | Gateway calls the model | Spoke `snet-aigw` → models private endpoint in the **same** spoke; never leaves the VNet |
| 3 | Gateway egress | `snet-aigw` → hub firewall: token counters (TCP 6380), identity, MCP backends |

## How the AI Gateway connects to the network

The AI Gateway is a **managed Azure service**, like Foundry or Key Vault: Microsoft runs it, it isn't a VM in your
VNet. It has two network sides, a front door and a back door, and they connect differently.

| Side | What it is | Where it lives | Used for |
|---|---|---|---|
| **Inbound** (front door) | The endpoint callers send requests to, `aigw-<name>-<id>.<region>-01.ai.gateway.azure.com` | **Microsoft's network, outside your VNets**, with a public IP. Protected by Microsoft Entra tokens, roles, and an optional IP filter | Agents and apps calling `chat-dev`, `chat-prod`, MCP tools |
| **Outbound** (back door) | Private routing: the gateway sends its own outgoing calls from inside your VNet | **`snet-aigw`**: the hub (`10.0.1.0/24`) in placement 1, the gateway VNet in placement 2, each spoke in placement 3. Delegated to `Microsoft.App/environments` and used only by the gateway | The gateway calling Foundry, its token-counter store, MCP servers |

That is why the diagrams show the endpoint outside the hub VNet: today the front door is a public Microsoft endpoint.
**`snet-aigw` belongs to the gateway, but only for its outgoing traffic.** Nothing calls into `snet-aigw`.

### What the firewall does

The firewall doesn't forward or route traffic *to* the gateway. It is the **egress control point**: every subnet has a
route that sends internet-bound traffic (`0.0.0.0/0`) to the firewall, which allows or blocks it. Both arrows that
touch the firewall are traffic **leaving** through it.

| Arrow in the diagrams | What actually happens |
|---|---|
| **Agent → firewall → gateway endpoint** (flow 1) | The agent in `snet-agent` calls the gateway's public host name. Its route sends the traffic to the hub firewall. The firewall checks its rules (`*.ai.gateway.azure.com` is allowed), translates the source to its own public IP, and sends it out over Microsoft's backbone to the gateway's public endpoint |
| **Gateway → firewall** (flow 3) | The gateway's outgoing calls leave from `snet-aigw`. Anything bound for the internet (its token-counter store on TCP 6380, identity endpoints, MCP servers such as Microsoft Learn) follows that subnet's route to the firewall, which allows or blocks it. When the firewall blocks TCP 6380, token limits silently stop working |
| **Gateway → Foundry** (flow 2) | **Doesn't touch the firewall** in placements 1 and 3. Foundry's private endpoint has a private IP in the spoke (`10.10.2.x`), reached over the hub–spoke peering (or inside the spoke). That route is more specific than `0.0.0.0/0`, so the traffic goes direct and stays private. In placement 2 the gateway VNet isn't peered to the spokes, so this path goes through the firewall (rule `aigw-to-spoke-private-endpoints`) |

### One request, hop by hop

The full path of one request and its response, with every subnet, route and firewall crossing, is under
[Placement 1: traffic flow in detail](#placement-1-traffic-flow-in-detail).

### Why the agent reaches the gateway through the firewall and a public endpoint

Two separate facts combine:

1. **The gateway has only one address callers can use today: its public endpoint.** It has no private IP in your
   network until its inbound private endpoint is approved. So every caller, an agent or an engineer, goes to that
   public address, the same way it would reach `login.microsoftonline.com` or any public Azure service.
2. **Every subnet's internet-bound traffic leaves through the firewall.** That is the landing zone's single exit door.
   When the agent goes to the gateway's public address, the route table sends it to the firewall first, and the
   firewall lets it out because `*.ai.gateway.azure.com` is on its allow list.

The firewall doesn't send traffic to the gateway on its own: it is the exit door on the agent's way out. With the
gateway's inbound private endpoint in the hub, the agent's traffic still goes through the firewall, but the firewall
reaches the gateway at its private IP instead of its public endpoint (see the Placement 1 [Architecture note](#architecture-note)).

### Why it is designed this way

| Point | Explanation |
|---|---|
| Model calls are private where it matters | The gateway → Foundry path, with your prompts and the models' answers, never leaves your network |
| The inbound side is public **today** | The gateway's inbound private endpoint is a preview that needs Microsoft's approval (`Microsoft.Network/AllowPrivateEndpoints`). Until then the front door is public, protected by Entra ID, roles and policies |
| The firewall controls everything that leaves | Agents and apps reach the gateway only through the hub firewall, and the gateway's own outgoing calls go through it too, so the firewall is the single exit point of the design |

### When the inbound private endpoint is approved

The gateway gets a **private IP** in a private endpoint subnet in the hub, and a private DNS zone for its host name.
Agents still go through the hub firewall, which now reaches the gateway at that private IP: the firewall keeps
inspecting every call, nothing leaves the private network, and you can turn off the gateway's public network access.
The requirements (hub endpoint subnet, spoke routes, network policies, firewall application rule and DNS proxy) are
in the Placement 1 [Architecture note](#architecture-note).

### Hardening available today

Set the gateway IP filter, `aiGateway.baseline.allowedClientCidrs`, to the **hub firewall's public IP** (shown in the
Azure portal on `pip-afw-hub-<region>`). The gateway then accepts calls only from traffic that left through the
landing zone's firewall, even when a caller has a valid token. That closes the public front door to everyone else.
Engineers who call the gateway from their own machines (for example to run the smoke tests) must then do so from the
jumpbox, or have their IP added to the list.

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

## Deployments: one folder per landing zone

Each landing zone is described by its own **deployment folder** on the machine that deploys it. The scripts read only
the folder you name (`-Config <name>`), so two landing zones never share a file or an ID:

```mermaid
flowchart LR
  subgraph REPO["Your clone of the repository"]
    direction TB
    CODE["infra/ · scripts/ · config/ templates<br/>(from Git)"]
    subgraph DEP["deployments/ (git-ignored)"]
      direction TB
      D1["contoso/<br/>landing-zone.yaml<br/>landing-zone.env<br/>.generated/"]
      D2["fabrikam/<br/>landing-zone.yaml<br/>landing-zone.env<br/>.generated/"]
    end
  end
  D1 -- "-Config contoso" --> LZ1["Landing zone contoso<br/>workload ailz · its subscriptions"]
  D2 -- "-Config fabrikam" --> LZ2["Landing zone fabrikam<br/>workload ailz2 · its subscriptions"]
  D1 -. "backup" .-> BK[("Team share or<br/>private repository")]
  D2 -. "backup" .-> BK
```

| Rule | Why |
|---|---|
| One folder per landing zone, with its own `landing-zone.env` | Updating or deleting a landing zone needs **its** file and IDs: another file deletes other resources |
| `deployments/` is outside Git, and no script overwrites a folder | A `git pull` or a second wizard run can't replace it; customer IDs are never committed |
| One workload name per subscription | Resource names are built from it: two deployments with the same workload in one subscription would share resources (the pre-check refuses it) |
| Back the folder up | It exists only where it was written |

Details: [Configure: one folder per deployment](02-configure.md#one-folder-per-deployment).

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

Deployment names: `<workload>-monitoring`, `-connectivity`, `-platform`, `-env-<name>`, `-insights`. The parameters of
each layer are written to `deployments/<name>/.generated/<layer>.parameters.json` before it runs.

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
