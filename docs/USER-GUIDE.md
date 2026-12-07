# Azure AI Landing Zone: User guide

The complete guide to the Azure AI Landing Zone in this repository: what it is, how it's built, how to deploy it
step by step, how to test every part of it, how to run agents on it, and how to remove it. Read it top to bottom the
first time; afterwards, use the contents below to jump to the chapter you need.

| | |
|---|---|
| **Who it's for** | Teams deploying the landing zone in their own Azure subscriptions, and colleagues presenting it. Notes marked **Presenting this** point out what's worth showing in a demo |
| **What you need to know** | Basic Azure (subscriptions, resource groups, the portal) and PowerShell. Everything else is explained here |
| **Also available as** | [USER-GUIDE.pdf](USER-GUIDE.pdf): the same guide as a printable document, diagrams included |
| **Reference pages** | Each chapter ends with a link to the detailed reference page for that stage (every setting, every option) |

## Contents

### Part 1: Understand

| Chapter | What you'll learn | Read it when |
|---|---|---|
| [1. Introduction](#c1) | What an AI landing zone is, what this one gives you, and how it's organised | First |
| [2. Architecture](#c2) | The four building blocks, the network, the two Foundry accounts, identities, monitoring | Before deploying, or to explain it to others |
| [3. How a request flows](#c3) | One prompt from an app to the model and back, and every check on the way | To understand what the gateway does |
| [4. Governance with aliases](#c4) | Aliases, limits, content safety, failover and automatic model selection | Before onboarding apps |
| [5. Design choices](#c5) | Hub, gateway placement, environments, spokes and every optional feature | Before writing the configuration |

### Part 2: Deploy

| Chapter | What you'll learn | Read it when |
|---|---|---|
| 6. The journey at a glance | Every stage on one page, with timings | *In progress* |
| 7. Prerequisites | Subscriptions, roles, tools, the environment values file | *In progress* |
| 8. Configure | The wizard, question by question, and the configuration file | *In progress* |
| 9. Pre-check | What's validated before anything is deployed, and capacity alternatives | *In progress* |
| 10. Deploy | The six layers in order, preview, redeploying after a change | *In progress* |

### Part 3: Test

| Chapter | What you'll learn | Read it when |
|---|---|---|
| 11. Testing strategy | Every kind of test, what it proves, where and when it runs | *In progress* |
| 12. Smoke tests: how they work | How the tests run, the evidence they collect, every option | *In progress* |
| 13. Smoke tests, one by one | All 23 tests: the theory, what each one does, its result and evidence | *In progress* |
| 14. The evidence report | The Markdown, HTML, PDF and JUnit reports, and how to read a failure | *In progress* |
| 15. Calling aliases yourself | Seeing which model answers, tripping a limit, embeddings | *In progress* |
| 16. Tests inside the network | Private DNS, refused direct access, firewall egress, the prompt agent | *In progress* |
| 17. Agent tests | The standard prompts explained, each agent's test and every option | *In progress* |
| 18. Seeing tests on the dashboard | Which tile each test fills, and when | *In progress* |

### Part 4: Use and operate

| Chapter | What you'll learn | Read it when |
|---|---|---|
| 19. Monitor | The dashboard tile by tile, workbooks, alerts, queries | *In progress* |
| 20. Agents | The three agent types: deploy, chat, remove | *In progress* |
| 21. Operate | Onboarding app teams, changing models and limits, adding an environment | *In progress* |

### Part 5: Remove

| Chapter | What you'll learn | Read it when |
|---|---|---|
| 22. Delete | What's removed, in what order, how long it takes, and why nothing is left | *In progress* |

### Appendices

| Appendix | Contents |
|---|---|
| A. Command reference | Every script and every option in one table *(in progress)* |
| B. Troubleshooting | Every known error, its cause and its fix *(in progress)* |
| C. Resource names | How every name is built from workload, environment and region *(in progress)* |
| D. Known preview limits | What the preview features can't do yet *(in progress)* |
| E. Costs | What costs money while idle, and what doesn't *(in progress)* |
| F. Glossary | The terms used in this guide *(in progress)* |

## Part 1: Understand

<a id="c1"></a>
### 1. Introduction

**A landing zone** is a prepared Azure environment that teams can build on without each one solving networking,
security, identity and monitoring from scratch. **An AI landing zone** adds what AI workloads need on top: model
deployments, a place to build agents, the data services agents use, and, most importantly, **one governed entry
point for every model call**.

This repository deploys that from **one configuration file** (`config/landing-zone.yaml`) with a handful of
PowerShell scripts and Bicep templates. It gives you:

| You get | Why it matters |
|---|---|
| **A private network** (hub and spoke, firewall, Bastion) | No AI service is reachable from the internet; all outbound traffic is filtered |
| **The AI Gateway**: one entry point for every model and tool | Every call is authenticated, limited, filtered for harmful content, logged and attributed to a caller |
| **Two Foundry accounts per environment**: one for models, one for agents | Agents can't reach models except through the gateway, so governance always applies |
| **Agent data services** (Cosmos DB, AI Search, Storage, Key Vault) | What Foundry's Agent Service needs, all private |
| **No keys anywhere** | Every caller uses a Microsoft Entra identity and a role, never a shared key |
| **Monitoring** (Log Analytics, Application Insights, a dashboard, workbooks, alerts) | You see who calls which model, with what result, and what it costs |
| **Tests and an evidence report** | Proof that every control works, in a document you can hand over |
| **Optional agents to try** | A Foundry hosted agent, a Container App agent and a prompt agent, all going through the gateway |

**How the repository is organised:**

| Folder | Contents |
|---|---|
| `config/` | Your configuration (`landing-zone.yaml`), the template, the schema, and examples |
| `infra/` | The Bicep templates, one file per deployment layer in `infra/layers/` |
| `scripts/` | Everything you run: wizard, pre-check, deploy, smoke test, delete, and `scripts/agents/` for the agents |
| `tests/` | The smoke tests and the tests you run inside the network |
| `agents/` | The code of the two agents that run as containers |
| `docs/` | This guide and the reference pages |

> **Presenting this:** the one-line pitch is *"every model call goes through one gateway that knows who's calling,
> limits them, filters content and logs it, and nothing is reachable from the internet."* Chapters 2 and 3 show
> how.

<a id="c2"></a>
### 2. Architecture

The landing zone has four building blocks:

| Building block | What it is |
|---|---|
| **Hub** | The shared network: a virtual network with Azure Firewall (controls all outbound traffic), Azure Bastion (secure access to the jumpbox) and the private DNS zones |
| **AI Gateway** | The single entry point for every model and MCP tool call: identity, limits, budgets, content safety, failover, telemetry |
| **Environments** | dev, test and prod, each in its own spoke network with its own Foundry accounts and data services. You enable the ones you need |
| **Monitoring** | One Log Analytics workspace, Application Insights, the dashboard, workbooks and alerts |

#### The big picture

```mermaid
flowchart TB
  APP["Apps, web chats and agents<br/>(each with its own<br/>Microsoft Entra identity)"]
  subgraph HUB["Hub network"]
    GW["AI Gateway<br/>identity · limits<br/>content safety<br/>failover · telemetry"]
    FW["Azure Firewall<br/>(all outbound traffic)"]
  end
  subgraph ENV["Environment, for example prod"]
    AGENTS["Foundry agents account<br/>project + Agent Service<br/>no models of its own"]
    MODELS["Foundry models account<br/>only the gateway<br/>may call it"]
    DATA["Cosmos DB · AI Search<br/>Storage · Key Vault"]
  end
  MON["Monitoring<br/>Log Analytics<br/>Application Insights<br/>dashboard · alerts"]
  LEARN["Microsoft Learn<br/>(MCP tool)"]
  APP -- "model and tool calls" --> GW
  AGENTS -- "gateway connection" --> GW
  GW -- "private endpoint" --> MODELS
  GW -- "tool calls" --> LEARN
  AGENTS --- DATA
  GW -. "telemetry" .-> MON
```

**The key idea:** the models account has no public access and accepts calls only from the gateway's identity, and the
agents account has no models of its own. So **every** model call, from an app, a web chat or a Foundry agent, goes
through the gateway, where it's authenticated, limited, filtered and logged.

#### Two Foundry accounts per environment

| Account | Holds | Who can call it |
|---|---|---|
| **Models** (`aif-<workload>-<env>-<region>-models-<id>`) | The model deployments: primary (`gpt-5-mini`), failover (the same model in another capacity pool), embeddings, and optionally more chat models | **Only the AI Gateway**, with its managed identity, through a private endpoint. Keys and public access are off |
| **Agents** (`aif-<workload>-<env>-<region>-ai-agents-<id>`) | The Foundry project where teams build agents, and the Agent Service (with Cosmos DB, AI Search and Storage). **No model deployments** | App teams and their agents. Agents reach models through the project's **gateway connection** |

Dev and prod never share a Foundry account. Optionally (`features.modelsProject`), the models account gets its own
project too, for the Foundry playground and evaluations; calls made there go to the models directly, not through the
gateway.

#### The network

```mermaid
flowchart TB
  subgraph HUBV["Hub VNet 10.0.0.0/22"]
    direction LR
    FWS["AzureFirewallSubnet<br/>firewall at 10.0.0.4"]
    BS["AzureBastionSubnet"]
    GWS["snet-aigw<br/>AI Gateway"]
  end
  subgraph SPOKE["Prod spoke VNet 10.11.0.0/21"]
    direction LR
    AG["snet-agent<br/>Agent Service"]
    PE["snet-pe<br/>private endpoints:<br/>Foundry ×2, Cosmos DB,<br/>AI Search, Storage,<br/>Key Vault"]
    APPS["snet-apps<br/>Container Apps"]
    JBS["snet-jumpbox<br/>jumpbox"]
  end
  HUBV <-- "VNet peering" --> SPOKE
  SPOKE -- "route 0.0.0.0/0" --> FWS
  FWS -- "allow list only" --> NET["Internet"]
```

| Rule | What it means |
|---|---|
| **Every PaaS service is private** | Public network access off; each has a private endpoint in `snet-pe`, and private DNS resolves its name to that private address |
| **All outbound traffic goes through the firewall** | Every spoke subnet routes `0.0.0.0/0` to the hub firewall, which allows Azure services, a short list of sites, and web browsing from the jumpbox only |
| **The gateway's endpoint is the only public door** | It accepts Microsoft Entra tokens only; behind it, everything is private |
| **You reach private resources through the jumpbox** | Azure Bastion from the portal, then Edge on the jumpbox (web chats, Foundry portal) |

Each environment gets its own `/21` spoke (dev `10.10.0.0/21`, prod `10.11.0.0/21` by default), so environments
never overlap.

#### Identities, not keys

```mermaid
flowchart LR
  subgraph WHO["Who calls"]
    U["People in<br/>access.runtimePrincipals"]
    P["The Foundry project's<br/>identity"]
    W["The spoke's workload<br/>identity (id-…-workload)"]
    H["A hosted agent's<br/>own identity"]
  end
  subgraph ROLES["Roles on the AI Gateway"]
    MU["AI Gateway Models User<br/>on each alias"]
    TU["AI Gateway Tools User<br/>on the learn tool server"]
  end
  GWB["The gateway's<br/>backend identity"] -- "Foundry roles" --> M["Models<br/>account"]
  U --> MU
  P --> MU
  W --> MU
  W --> TU
  H --> MU
  H --> TU
  U --> TU
```

| Identity | Used by | What it may do |
|---|---|---|
| **You and your teams** (`access.runtimePrincipals`) | Scripts, tests, your apps | Call the environment's aliases and tools; use the Foundry project |
| **The Foundry project** | Prompt agents | Call the environment's aliases through the gateway connection |
| **The workload identity** (`id-<workload>-<env>-<region>-workload`) | Container Apps (web chats) | Call the aliases and Microsoft Learn; pull images from the private registry |
| **A hosted agent's identity** | The hosted agent | Call its alias and Microsoft Learn (the deploy script grants this) |
| **The gateway's backend identity** | The AI Gateway | Call the models account. Nothing else can |

Roles are granted **per alias**, so on a gateway shared by several environments, dev's identities can't call prod's
aliases. The smoke tests prove it.

#### Monitoring

| Source | Goes to | You see it in |
|---|---|---|
| The gateway's OpenTelemetry (every model and tool call: caller, alias, model that answered, status, latency) | Application Insights → Log Analytics (`OTelSpans`) | The dashboard's AI Gateway tiles |
| Foundry metrics (requests, tokens, latency, estimated cost) | Log Analytics (`AzureMetrics`) | The dashboard's Foundry tiles |
| Firewall logs (allowed and denied traffic) | Log Analytics (`AZFW*` tables) | The dashboard's firewall tiles |
| Budgets and alerts | Azure Monitor | Email to `monitoring.alertEmails` |

> **Presenting this:** open the dashboard *AI Landing Zone - Monitoring* next to this diagram: every tile maps to a
> box above.

Full reference: [Architecture](00-architecture.md).

<a id="c3"></a>
### 3. How a request flows

What happens when an app or agent sends one prompt to the alias `chat-prod`:

```mermaid
sequenceDiagram
  autonumber
  participant App as App or agent
  participant Entra as Entra ID
  participant GW as AI Gateway
  participant FM as Foundry models
  participant AI as App Insights
  App->>Entra: Get a token
  Entra-->>App: Token
  App->>GW: Prompt, model = chat-prod
  GW->>GW: Token and role valid?
  GW->>GW: Within the limits?
  GW->>GW: Content safety
  GW->>FM: gpt-5-mini (private endpoint)
  alt Throttled (429) or failing (5xx)
    GW->>FM: Retry on gpt-5-mini-dz
  end
  FM-->>GW: Answer
  GW-->>App: Answer + model that answered
  GW-)AI: Telemetry
```

| Step | What's checked | If it fails |
|---|---|---|
| 1–2 | The caller has a Microsoft Entra identity | No token: **401** |
| 4 | The caller has *AI Gateway Models User* on this alias | No role: **403** |
| 5 | Tokens per minute, requests per minute, dollars per day, per caller | Over a limit: **429** (rate or tokens) or **403** (budget) |
| 6, 8 | Harmful content and jailbreaks, at the gateway and in Foundry's content filter | Blocked: **400** (`content_filter`) |
| 7 | The primary model answers | 429 or 5xx: the gateway retries on the failover model |
| 9 | — | The response says which model answered (`"model": "gpt-5-mini-2025-08-07"`) |
| 10 | — | Everything is logged with the caller's identity |

The app never sees a key, a deployment name or the models account's address: only the alias and its token.

<a id="c4"></a>
### 4. Governance with aliases

An **alias** is the name an app puts in the `model` field. Behind it, the gateway decides which model deployments
serve the call and which rules apply. Apps never change when you change models: you change the alias.

```mermaid
flowchart LR
  C["chat-prod"] --> M1["gpt-5-mini<br/>GlobalStandard"]
  C -. "failover on 429 / 5xx" .-> M2["gpt-5-mini-dz<br/>DataZoneStandard"]
  A["chat-auto-prod<br/>(optional)"] --> R{{"model router<br/>picks per prompt"}}
  R --> N["gpt-5-nano"]
  R --> M1
  R --> G5["gpt-5"]
  E["embeddings-prod"] --> EM["text-embedding-3-large"]
```

| Alias | What it's for | Rules |
|---|---|---|
| **`chat-<env>`** | The chat alias for apps and agents | Prefers the primary model; fails over to the failover model on 429 and 5xx. Daily token limit and daily dollar budget per caller |
| **`chat-auto-<env>`** (optional) | **Automatic model selection** (AI Gateway preview): for each prompt, Foundry's model router picks among the primary and the additional models | Same daily limits. Objective `Balanced`, `Quality` or `Cost`. No failover (a preview limit) |
| **`embeddings-<env>`** | Turning text into vectors, for search and retrieval | Daily token limit |
| **`test-token-limit-<env>`** | Test only: 50 tokens per minute | The smoke test expects **429** |
| **`test-cost-limit-<env>`** | Test only: a $0.000001 daily budget | The smoke test expects **403** |
| **`test-failover-<env>`** | Test only: a primary with 1K tokens per minute, and a backup | The smoke test expects every call to succeed under load |

**The limits, in layers:**

| Where | What | Set in |
|---|---|---|
| Whole gateway, per caller | Tokens per minute, requests per minute, dollars per day | `aiGateway.baseline` |
| Each model, per caller | Tokens per minute | `environments.<env>.governance.tokensPerMinutePerCaller` |
| Each chat alias, per caller | Tokens per day, dollars per day | `governance.tokensPerDayPerCaller`, `costPerCallerPerDay` |
| Each environment | A monthly Azure budget with alerts | `governance.monthlyBudget` |
| Every model deployment | Foundry's content filter (harmful content, jailbreaks, protected material) | `governance.contentSafetySeverity` |

**Automatic model selection** (`chat-auto-<env>`): model router ranks the alias's models for each prompt.
`Balanced` weighs quality against cost, `Quality` favours stronger models, `Cost` cheaper ones. In our tests,
`Balanced` sent prompts to `gpt-5-nano` and `Quality` mostly to `gpt-5-mini`; model router decides, and every
response says which model answered. See [Appendix D](#appendix-d) for its preview limits.

**MCP tools** go through the gateway too. The `learn` tool server publishes Microsoft Learn's search tools with a
rate limit and a block list (code-sample tools are refused), and callers need *AI Gateway Tools User* on it.

<a id="c5"></a>
### 5. Design choices

Before writing the configuration, decide five things. The wizard asks about all of them.

```mermaid
flowchart TB
  H["1. Hub"] -- "new · existing · none" --> G["2. AI Gateway placement"]
  G -- "hub · dedicated ·<br/>perEnvironment" --> E["3. Environments"]
  E -- "dev · test · prod" --> SP["4. Spoke, per environment"]
  SP -- "new · existing" --> F["5. Optional features"]
  F --> C(["Write the configuration"])
```

| Choice | Options | Choose |
|---|---|---|
| **Hub** (`hub.mode`) | `new`, `existing`, `none` | `new` for a fresh landing zone; `existing` to plug into your organisation's hub; `none` for an isolated lab |
| **Gateway placement** (`aiGateway.placement`) | `hub`, `dedicated`, `perEnvironment` | `hub` (default) for one gateway shared by all environments; `perEnvironment` when environments must be fully separate |
| **Environments** | `dev`, `test`, `prod` | Each one you enable gets its own spoke, Foundry accounts and data services, in its own subscription if you want |
| **Spoke** (`spoke.mode`) | `new`, `existing` | `new` unless your network team provides the VNet |
| **Regions** | Per environment | Foundry must be in the spoke's region; AI Search and Cosmos DB may be elsewhere if a region has no capacity (the pre-check offers alternatives) |

**Optional features**, per environment in `environments.<env>.features`:

| Feature | Default | What it adds | Turn it on when |
|---|---|---|---|
| `jumpbox` | Asked | A Windows VM in the spoke, reached through Bastion | You need to open private pages (web chats, Foundry portal) or run the in-network tests. Needed by the agent scripts |
| `gatewayConnection` | `true` | The Foundry project's connection to the gateway | Prompt agents should use gateway models |
| `modelsProject` | `false` | A Foundry project on the models account (playground, evaluations; bypasses the gateway) | Teams need the Foundry playground on the deployments themselves |
| `testAliases` | `true` | The three test aliases with tiny limits | Always: the smoke tests use them to prove 429, 403 and failover |
| `containerRegistry` | `false` | A private Container Registry | You'll run container agents (Foundry hosted agent, Container App agent) |
| `containerAppsEnvironment` | `false` | A private Container Apps environment | You'll run web chats or other container apps |
| `autoModelSelection` | `false` | The `chat-auto-<env>` alias, plus `foundry.models.additional` | You want model router to pick the model per prompt (preview) |
| `keyVaultPurgeProtection` | `false` | Key Vault purge protection | Your policy requires it. Off, deleting the landing zone leaves nothing; on, a deleted vault's name stays taken for 7 days |

Full reference: [Configure](02-configure.md), section by section.

---

*Parts 2 to 5 and the appendices are being written; their chapters are listed in the [contents](#contents).*

<a id="appendix-d"></a>
