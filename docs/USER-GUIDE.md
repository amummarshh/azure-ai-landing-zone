# Azure AI Landing Zone: User guide

The complete guide to the Azure AI Landing Zone in this repository: what it is, how it's built, how to deploy it
step by step, how to test every part of it, how to run agents on it, and how to remove it. Read it top to bottom the
first time; afterwards, use the contents below to jump to the chapter you need.

> **Disclaimer:** this code is provided **as is**, without warranty of any kind. Deploy and test it in a **test environment** first, and review it against your organization's security, compliance and cost requirements, before using it in production. You're responsible for the resources it deploys and their costs.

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
| [6. The journey at a glance](#c6) | Every stage on one page, with timings | First, to plan your time |
| [7. Prerequisites](#c7) | Subscriptions, roles, tools, the environment values file | Before anything else |
| [8. Configure](#c8) | The wizard, question by question, and the configuration file | To write your configuration |
| [9. Pre-check](#c9) | What's validated before anything is deployed, and capacity alternatives | Before every deployment |
| [10. Deploy](#c10) | The six layers in order, preview, redeploying after a change | To deploy, and after every change |

### Part 3: Test

| Chapter | What you'll learn | Read it when |
|---|---|---|
| [11. Testing strategy](#c11) | Every kind of test, what it proves, where and when it runs | To choose which tests to run |
| [12. Smoke tests: how they work](#c12) | How the tests run, the evidence they collect, every option | Before running the smoke tests |
| [13. Smoke tests, one by one](#c13) | All 23 tests: the theory, what each one does, its result and evidence | To understand a result, or explain it |
| [14. The evidence report](#c14) | The Markdown, HTML, PDF and JUnit reports, and how to read a failure | To read or share the results |
| [15. Calling aliases yourself](#c15) | Seeing which model answers, tripping a limit, embeddings | To see an alias at work, or demonstrate it |
| [16. Tests inside the network](#c16) | Private DNS, refused direct access, firewall egress, the prompt agent | After network or firewall changes |
| [17. Agent tests](#c17) | The standard prompts explained, each agent's test and every option | After deploying an agent |
| [18. Seeing tests on the dashboard](#c18) | Which tile each test fills, and when | 5-15 minutes after testing |

### Part 4: Use and operate

| Chapter | What you'll learn | Read it when |
|---|---|---|
| [19. Monitor](#c19) | The dashboard tile by tile, workbooks, alerts, queries | Daily, and when an alert fires |
| [20. Agents](#c20) | The three agent types: deploy, chat, remove | To try agents on the landing zone |
| [21. Operate](#c21) | Onboarding app teams, changing models and limits, adding an environment | For every change after the first deploy |

### Part 5: Remove

| Chapter | What you'll learn | Read it when |
|---|---|---|
| [22. Delete](#c22) | What's removed, in what order, how long it takes, and why nothing is left | When you're done |

### Appendices

| Appendix | Contents |
|---|---|
| [A. Command reference](#appendix-a) | Every script and every option in one table |
| [B. Troubleshooting](#appendix-b) | Every known error, its cause and its fix |
| [C. Resource names](#appendix-c) | How every name is built from workload, environment and region |
| [D. Known preview limits](#appendix-d) | What the preview features can't do yet |
| [E. Costs](#appendix-e) | What costs money while idle, and what doesn't |
| [F. Glossary](#appendix-f) | The terms used in this guide |

## Part 1: Understand

<a id="c1"></a>
### 1. Introduction

**A landing zone** is a prepared Azure environment that teams can build on without each one solving networking,
security, identity and monitoring from scratch. **An AI landing zone** adds what AI workloads need on top: model
deployments, a place to build agents, the data services agents use, and, most importantly, **one governed entry
point for every model call**.

This repository deploys that from **one configuration file** (`deployments/contoso/landing-zone.yaml`) with a handful of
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
| Foundry request logs (requests, tokens, status, latency) | Log Analytics (`AzureDiagnostics`, category `RequestResponse`) | The dashboard's Foundry tiles |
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

## Part 2: Deploy

<a id="c6"></a>
### 6. The journey at a glance

Every stage, in order. Each one has its own chapter.

```mermaid
flowchart TB
  subgraph SETUP["Set up"]
    direction LR
    P["7. Prerequisites<br/>~10 min, once"] --> C["8. Configure<br/>deployments/#lt;name#gt;/<br/>~10 min"] --> K["9. Pre-check<br/>3-6 min"] --> D["10. Deploy<br/>60-90 min"] --> B["Back up<br/>deployments/#lt;name#gt;/"]
  end
  subgraph USE["Use"]
    direction LR
    T["Part 3. Test<br/>5-15 min"] --> M["19. Monitor"] --> X["22. Delete<br/>~30 min"]
    T --> A["20. Agents<br/>optional"] --> X
  end
  SETUP --> USE
```

`<name>` is your deployment's name, for example `contoso`.

| Stage | Command | Ends with |
|---|---|---|
| Prerequisites | `./scripts/Initialize-Prerequisites.ps1 -Config <name>` | `All N prerequisites are met.` |
| Configure | `./scripts/New-LandingZoneConfig.ps1 -Name <name>` | `deployments/<name>/landing-zone.yaml` written |
| Pre-check | `./scripts/Test-LandingZoneConfig.ps1 -Config <name>` | `Pre-check PASSED` |
| Deploy | `./scripts/Deploy-LandingZone.ps1 -Config <name>` | `Deployment complete.` and a reminder to back up `deployments/<name>/` |
| Test | `./scripts/Invoke-SmokeTest.ps1 -Config <name> -Environment prod` | `Failed: 0` and a report |
| Delete | `./scripts/Remove-LandingZone.ps1 -Config <name> -All` | `Removal complete.` |

Run everything from **your machine**, in the repository folder, in **PowerShell 7**. Keep the computer awake during the
deploy and the delete: they run for a long time, and a sleeping computer pauses the script (Azure keeps working, but
the script's timings then include the sleep).

<a id="c7"></a>
### 7. Prerequisites

**What you need:**

| Item | Detail |
|---|---|
| **Subscriptions** | The ones your configuration names: the hub (connectivity), the AI Gateway, monitoring, and one per environment. Several can be the same subscription |
| **Your role** | In each of them: **Owner**, or **Contributor + Role Based Access Control Administrator**: the landing zone creates role assignments |
| **Model quota** | Enough for every environment's models in the same subscription and region (they share quota). The pre-check verifies it |
| **Tools** | PowerShell 7.4+, Azure CLI 2.75+, Git. The prerequisites script installs the rest |

**Step 1.** Get the code:

```powershell
git clone https://github.com/amummarshh/azure-ai-landing-zone.git; cd azure-ai-landing-zone
```

**Step 2.** Sign in to your tenant:

```powershell
az login --tenant <tenant-id>
```

**Step 3.** Your environment values. Each landing zone has its own folder, `deployments/<name>/` (see
[Configure](#c8)). When you start from a template, its `landing-zone.env` holds the IDs the configuration refers to
(`${env:NAME}`); the wizard writes them straight into the configuration instead. Create the folder from a template
and fill in the file:

**Command** (`<name>` is your deployment's name):

```powershell
./scripts/New-LandingZoneConfig.ps1 -Name <name> -FromTemplate full
```

Example, for the deployment `contoso`:

```powershell
./scripts/New-LandingZoneConfig.ps1 -Name contoso -FromTemplate full
```

| Value | What to enter | How to find it |
|---|---|---|
| `AILZ_TENANT_ID` | Your Microsoft Entra tenant ID | `az account show --query tenantId -o tsv` |
| `AILZ_HUB_SUBSCRIPTION_ID` | The connectivity subscription (hub, and the gateway with placement `hub`) | `az account list -o table` |
| `AILZ_CORP_SUBSCRIPTION_ID` | The subscription for the environments | `az account list -o table` |
| `AILZ_OPERATOR_OBJECT_ID` | Your own object ID (you get access to the models and projects) | `az ad signed-in-user show --query id -o tsv` |
| `AILZ_ALERT_EMAIL` | Who receives alerts and budget notifications | — |
| `AILZ_JUMPBOX_PASSWORD` | Leave empty: the deploy asks for it | — |

**Step 4.** Run the prerequisites script. It checks each item and offers to fix what's missing, one at a time:

**Command** (`<name>` is your deployment's name):

```powershell
./scripts/Initialize-Prerequisites.ps1 -Config <name>
```

Example, for the deployment `contoso`:

```powershell
./scripts/Initialize-Prerequisites.ps1 -Config contoso
```

| It checks | It offers to fix |
|---|---|
| PowerShell 7, Azure CLI 2.75+, Bicep | Installs or upgrades them |
| The `aigateway` Azure CLI extension (preview) | Microsoft's installer, checked by its SHA-256 |
| The `powershell-yaml` and `Pester` modules | `Install-Module -Scope CurrentUser` |
| Your sign-in, the tenant and every subscription | Tells you what to do |
| 18 resource providers in every subscription | Registers the missing ones (1-5 minutes) |
| With a new hub: the `Microsoft.Network/AllowBringYourOwnPublicIpAddress` feature in the connectivity subscription (the firewall and Bastion public IPs need it in some subscriptions) | Registers it and waits for `Registered` |

It ends with a report: **Ready**, **Fixed**, **Declined**, **Failed** or **Action needed** per item, then
`All N prerequisites are met.` Options: `-Yes` fixes everything without asking; `-NonInteractive` only reports.

Full reference: [Prerequisites](01-prerequisites.md), [Prepare Azure](03-precheck.md).

<a id="c8"></a>
### 8. Configure

Each landing zone you deploy is a **deployment**: its own folder, `deployments/<name>/` (here `contoso`), with its
configuration `landing-zone.yaml`, its IDs `landing-zone.env` and the `.generated/` parameters of each deploy. Every
script takes the deployment's name: `-Config contoso`. Create it in **one** of two ways.

**Option A, the wizard:** it asks the questions and writes your answers, IDs included.

**Command** (`<name>` is your deployment's name):

```powershell
./scripts/New-LandingZoneConfig.ps1 -Name <name>
```

Example, for the deployment `contoso`:

```powershell
./scripts/New-LandingZoneConfig.ps1 -Name contoso
```

**Option B, a template:** you edit a file yourself.

1. Pick a template: `full` (`config/landing-zone.example.yaml`, every setting with a comment), or the closest
   scenario: `existing-hub`, `existing-spoke`, `dedicated-gateway`, `per-environment-gateway` (`config/examples/`).
2. Create your folder from it. The command copies the template into `deployments/<name>/` as `landing-zone.yaml`, your
   own copy, plus an empty `landing-zone.env`. The template itself stays unchanged.

   **Command** (`<name>` is your deployment's name, `<template>` a template name):

   ```powershell
   ./scripts/New-LandingZoneConfig.ps1 -Name <name> -FromTemplate <template>
   ```

   Example, for the deployment `contoso`, from the `full` template:

   ```powershell
   ./scripts/New-LandingZoneConfig.ps1 -Name contoso -FromTemplate full
   ```

3. Edit your copy, `deployments/contoso/landing-zone.yaml`, and replace the values with yours.
4. Fill in your IDs and emails in `deployments/contoso/landing-zone.env` ([chapter 7](#c7), step 3).

Details: [Configure: Option B](02-configure.md#option-b-start-from-a-template).

**Two names, for two different things:**

`<name>` is your deployment's name, for example `contoso`.

| Name | What it is for | Where you see it | Rules | Example |
|---|---|---|---|---|
| **Deployment name** | The folder on your machine that holds the landing zone's files | `deployments/<name>/`, `-Config <name>` | 2-31 lowercase letters, digits, hyphens | `contoso`, `customer-a-prod` |
| **Workload name** (`workload:` in the file) | The start of every resource name in Azure | `rg-ailz2-prod-eus2-ai`, `aigw-ailz2-eus2` | 2-6 lowercase letters or digits | `ailz2` |

They can differ, for example a descriptive folder `customer-a-prod` for the short workload `custa`. **Simplest: use
the same word for both.** Leave out `-Name` and the wizard offers the workload name as the deployment name.

**Why one folder per deployment.** You need a landing zone's own file to update or delete it: the delete script
removes what that file describes. So:

| Safeguard | Protects against |
|---|---|
| `deployments/` is git-ignored | `git pull`, `reset` or `checkout` overwriting or deleting a configuration; IDs being committed |
| An existing folder is never overwritten | A second wizard run replacing the first landing zone's file |
| Each folder has its own `landing-zone.env`, and a script clears values loaded from another deployment's file | Deployment 1 running with deployment 2's subscription IDs, even in the same PowerShell window |
| The pre-check refuses a workload name another deployment uses in the same subscription | Two configurations deploying and deleting the same resources |
| Without `-Config`, scripts run only when there is exactly one deployment | Acting on a deployment you didn't choose |
| The delete asks you to type the workload name | Deleting the wrong landing zone |

**Back up the folder** after each deploy (the script reminds you): a team share, or a private repository with
`git add -f deployments/contoso/landing-zone.yaml` (never the `.env` file). Details: [Configure](02-configure.md#back-up-your-deployment-folder).

**The wizard, question by question:**

| Section | It asks | Notes |
|---|---|---|
| **General** | Tenant ID, **workload name** (2-6 lowercase letters or digits), **deployment name** (default: the workload name), cost center and owner tags | The workload name is in every resource name: use a **new** one for each fresh landing zone (`ailz5`, `ailz6`…). The deployment name is the folder; a taken one is refused |
| **Hub** | Mode (`new`, `existing`, `none`); for `new`: subscription, region, names (Enter = `auto`), address space (`/22`), firewall and Bastion SKUs; for `existing`: the VNet, its firewall IP, the DNS zones' resource group | See [Design choices](#c5) |
| **AI Gateway** | Placement; its subnet; gateway-wide limits (tokens and requests per minute, dollars per day, per caller); content safety threshold | The limits apply to every caller, on every alias |
| **Monitoring** | Alert emails; an existing Log Analytics workspace (Enter = create one); log retention | Budgets are created only when an email is set |
| **Each environment** (dev, test, prod) | Whether you need it; subscription; region; spoke (`new` or `existing`, name, `/21` address space) | Prod defaults to `10.11.0.0/21`, dev to `10.10.0.0/21` |
| | Foundry account names (Enter = `auto`), project name; capacity of the primary, failover and embeddings models (thousands of tokens per minute) | The model **names** are fixed: don't change `gpt-5-mini` or `text-embedding-3-large` |
| | AI Search SKU; tokens per minute, tokens per day, dollars per day per caller; monthly budget | |
| | **Give yourself access?** Then an optional Entra group | **Answer yes**: without it, the smoke test and agent scripts can't call the models (403) |
| | The optional features: jumpbox, gateway connection, models project, test aliases, container registry, Container Apps environment, `chat-auto` | Each explained in [Design choices](#c5). Key Vault purge protection is written as `false` |
| | With `chat-auto`: the capacity of `gpt-5-nano` and `gpt-5`, and the objective (`Balanced`, `Quality`, `Cost`) | |
| | The jumpbox VM size (it lists the sizes your subscription can use) | |

**What the file looks like** (one environment, shortened):

```yaml
workload: ailz5
hub:
  mode: new
  new: { subscriptionId: "${env:AILZ_HUB_SUBSCRIPTION_ID}", region: eastus2, addressSpace: 10.0.0.0/22 }
aiGateway:
  placement: hub
  baseline: { tokensPerMinutePerCaller: 50000, requestsPerMinutePerCaller: 300, costPerCallerPerDay: "20" }
environments:
  prod:
    enabled: true
    subscriptionId: "${env:AILZ_CORP_SUBSCRIPTION_ID}"
    region: eastus2
    spoke: { mode: new, addressSpace: 10.11.0.0/21 }
    foundry:
      models:
        primary:    { deploymentName: gpt-5-mini, modelName: gpt-5-mini, modelVersion: "2025-08-07", skuName: GlobalStandard, capacity: 50 }
        failover:   { deploymentName: gpt-5-mini-dz, modelName: gpt-5-mini, modelVersion: "2025-08-07", skuName: DataZoneStandard, capacity: 50 }
        embeddings: { deploymentName: text-embedding-3-large, modelName: text-embedding-3-large, modelVersion: "1", skuName: GlobalStandard, capacity: 50 }
    access:
      runtimePrincipals:
      - { objectId: "${env:AILZ_OPERATOR_OBJECT_ID}", type: User }
    features:
      jumpbox: true
      testAliases: true
      keyVaultPurgeProtection: false
```

**Three rules that avoid most problems:**

| Rule | Why |
|---|---|
| Change the workload name in **one** place (`workload:`) | Every name is derived from it. A find-and-replace can also change model names (`text-embedding-3-large`) and break the deploy |
| Keep yourself in `access.runtimePrincipals` | Otherwise nobody may call the models |
| Run the pre-check after **every** change | It catches mistakes before Azure does |

Full reference: [Configure](02-configure.md), every setting.

<a id="c9"></a>
### 9. Pre-check

The pre-check validates your configuration **and** your Azure environment before anything is created. It changes
nothing, with two announced exceptions: a temporary AI Search service to test capacity (deleted right away), and the
alternatives you accept, which it writes into your file.

**Command** (`<name>` is your deployment's name):

```powershell
./scripts/Test-LandingZoneConfig.ps1 -Config <name>
```

Example, for the deployment `contoso`:

```powershell
./scripts/Test-LandingZoneConfig.ps1 -Config contoso
```

| Area | What it checks |
|---|---|
| Configuration | Required values, valid modes, name lengths, `chat-auto` settings, Key Vault purge protection |
| Address plan | No overlap between the hub, a dedicated gateway network and every spoke |
| Access | Your sign-in, the tenant, and Owner (or Contributor + RBAC administrator) in every subscription |
| Hub | The hub is free or already this landing zone's |
| Quota | Every model's capacity, for all environments in the same subscription and region together |
| Capacity | AI Gateway offered in the region; the jumpbox size available; Cosmos DB allowed; AI Search capacity (temporary service) |
| Names | Every globally unique name is free; nothing soft-deleted blocks a name (for example a Key Vault with purge protection) |

**When something has no capacity**, it doesn't just fail: it looks for an alternative (another region for AI Search or
Cosmos DB, another VM size for the jumpbox, another deployment type or capacity for a model), asks you to confirm
it, and saves it in your configuration:

```text
    !!  Environment prod (AI Search): eastus2: no capacity (InsufficientResourcesAvailable). Looking for an alternative.
    ->  AI Search in eastus: has capacity (Azure accepted a test service; deleted again)
        Use it? This sets environments.prod.data.searchLocation = eastus in deployments/contoso/landing-zone.yaml. [y] yes / [n] no, look for another: y
    OK  Saved: searchLocation: eastus
```

It ends with `Pre-check PASSED`, or `Pre-check FAILED: N error(s)` with each error marked `XX` and what to change.

| Option | What it does |
|---|---|
| `-SkipAzureChecks` | Checks only the file (offline, or in a pull request) |
| `-SkipCapacityTest` | Skips the temporary AI Search service |
| `-NonInteractive` | Never asks (pipelines) |

Full reference: [Pre-check](03-precheck.md).

<a id="c10"></a>
### 10. Deploy

**First, it checks.** If no full pre-check of these exact files passed in the last 24 hours (never run, too old, or
a file edited since), the deploy runs the full pre-check itself, with the same questions: if AI Search has no
capacity, it offers another region and then deploys there. Otherwise it runs the quick checks (a few seconds). Either
way it stops, deploying nothing, if the checks fail. Details: [Checks the deploy runs first](04-deploy.md#checks-the-deploy-runs-first).

The deployment runs in **six layers**, each a separate Azure deployment named `<workload>-<layer>`. Each layer uses
what the layers before it created.

```mermaid
flowchart TB
  subgraph SHARED["Shared: once per landing zone"]
    direction LR
    L1["1. Monitoring<br/>2 min"] --> L2["2. Connectivity<br/>hub · 10-15 min"] --> L3["3. AI platform<br/>gateway · 3-5 min"]
  end
  subgraph PERENV["Per environment, then finishing"]
    direction LR
    L4["4. Environment<br/>each · 25-40 min"] --> L5["5. Insights<br/>2 min"] --> L6["6. Post-deployment<br/>3-10 min"]
  end
  SHARED --> PERENV
```

| # | Layer | Creates | When |
|---|---|---|---|
| 1 | **Monitoring** | Log Analytics, the gateway's Application Insights, the alert action group | Always |
| 2 | **Connectivity** | The hub: VNet, Azure Firewall and its policy, Bastion, the private DNS zones | `hub.mode: new` |
| 3 | **AI platform** | The AI Gateway, its backend identity, the MCP tool servers (`learn`) | Placement `hub` or `dedicated` |
| 4 | **Environment** | Per environment: the spoke, both Foundry accounts and their model deployments, Cosmos DB, AI Search, Storage, Key Vault, private endpoints, identities, the jumpbox, the registry and Container Apps environment if enabled, and on the gateway its model provider, aliases and roles | Each enabled environment |
| 5 | **Insights** | The dashboard *AI Landing Zone - Monitoring*, workbooks, alerts | Always |
| 6 | **Post-deployment** | The gateway's baseline policies and its OpenTelemetry export | Each gateway |

**Step 1.** Preview (optional). On a brand-new landing zone only the first layer can be previewed, because the later
ones need its outputs; the pre-check already validated the rest.

**Command** (`<name>` is your deployment's name):

```powershell
./scripts/Deploy-LandingZone.ps1 -Config <name> -WhatIf
```

Example, for the deployment `contoso`:

```powershell
./scripts/Deploy-LandingZone.ps1 -Config contoso -WhatIf
```

**Step 2.** Deploy. It asks for the jumpbox password when it reaches the environment layer:

**Command** (`<name>` is your deployment's name):

```powershell
./scripts/Deploy-LandingZone.ps1 -Config <name>
```

Example, for the deployment `contoso`:

```powershell
./scripts/Deploy-LandingZone.ps1 -Config contoso
```

Each layer prints `OK  Layer <name> deployed`; the run ends with
`Deployment complete. Next: ./scripts/Invoke-SmokeTest.ps1 …`. If a layer fails, the script explains the cause and
what to change; temporary problems (a new role assignment not active yet, two changes on one resource at once) are
retried once automatically. Fix the cause and **run the same command again**: finished layers are confirmed quickly.

**Deploying one layer at a time.** `-Layer` deploys only the layers you name, `-Environment` only those
environments. Useful when different teams own the hub and the environments, or after a change:

`<name>` is your deployment's name, for example `contoso`.

| You changed | Command |
|---|---|
| An environment's settings (features, models, limits, `chat-auto`, access) | `./scripts/Deploy-LandingZone.ps1 -Config <name> -Layer environments -Environment prod` |
| Firewall or hub settings | `./scripts/Deploy-LandingZone.ps1 -Config <name> -Layer connectivity` |
| The gateway's settings | `-Layer platform`, then `-Layer postdeploy` |
| The dashboard, workbooks or alerts | `-Layer insights` |
| Added an environment | `-Layer environments -Environment <new>`, then `-Layer insights,postdeploy` |

Add `-WhatIf` to preview any of them: `+` creates, `~` changes, `-` deletes, `!` redeploys unchanged.

**Check the result** in the Azure portal: the resource groups `rg-<workload>-…` exist, and under *Subscriptions ›
Deployments* every `<workload>-…` deployment shows *Succeeded*.

> **Presenting this:** deploy the day before. Show the `-WhatIf` of a small change (for example turning on
> `chat-auto`) to show that a change touches only what it should.

Full reference: [Deploy](04-deploy.md).

## Part 3: Test

<a id="c11"></a>
### 11. Testing strategy

A landing zone makes promises: nothing is public, every call is governed, limits and safety work, environments are
separated. Each kind of test proves some of them.

| Kind of test | Proves | Runs from | Time | Chapter |
|---|---|---|---|---|
| **Smoke tests** (23) | The resources are configured as promised; the gateway authenticates, answers, limits, fails over and filters; MCP tools are governed | Your machine | 2-5 min | [12](#c12), [13](#c13) |
| **Evidence report** | The same, as a document: every request and raw response | Generated by the smoke tests | — | [14](#c14) |
| **Calling aliases yourself** | What each alias does, which model answers, how a limit trips | Your machine | minutes | [15](#c15) |
| **Tests inside the network** | Names resolve privately, Foundry refuses direct calls, outbound traffic is filtered, prompt agents reach their model | The jumpbox | ~5 min | [16](#c16) |
| **Agent tests** | Agents reach their models and tools only through the gateway, with safety, memory and grounding | Your machine (relayed through the jumpbox) | ~5 min each | [17](#c17) |
| **Dashboard** | The calls are visible: who, which alias, which model, which status | The Azure portal | 5-15 min after | [18](#c18) |

**What each smoke test group exercises:**

```mermaid
flowchart LR
  G1["Landing zone<br/>resources (6)"] --> RES["Gateway, Foundry,<br/>private endpoints,<br/>policies, telemetry"]
  G2["Model access (4)"] --> GW["Identity, routing,<br/>content safety"]
  G3["Automatic model<br/>selection (4)"] --> MR["chat-auto and<br/>model router"]
  G4["Environment<br/>isolation (2)"] --> RB["Alias-scoped<br/>roles"]
  G5["Governance:<br/>test aliases (3)"] --> LIM["Limits, budgets,<br/>failover"]
  G6["MCP tools (4)"] --> MCP["The learn<br/>tool server"]
```

**When to run what:**

| Moment | Run |
|---|---|
| After every deployment or change | The smoke tests |
| Before handing over to a customer or auditor | The smoke tests, and share the PDF report |
| After changing network or firewall settings | The tests inside the network |
| After deploying an agent | Its agent test |
| To demonstrate | Calling aliases yourself, then the dashboard |

<a id="c12"></a>
### 12. Smoke tests: how they work

`scripts/Invoke-SmokeTest.ps1` runs the Pester tests in `tests/smoke/` against **one environment**. It reads the
environment's deployment outputs (the gateway, the aliases, the Foundry accounts…), calls the gateway's public endpoint
with **your** Microsoft Entra token, and reads Azure Resource Manager. Every step is recorded as **evidence**: the
exact command or HTTP request (tokens redacted), the HTTP status and the raw response.

**Run it** as a user listed in the environment's `access.runtimePrincipals`:

**Command** (`<name>` is your deployment's name):

```powershell
./scripts/Invoke-SmokeTest.ps1 -Config <name> -Environment prod
```

Example, for the deployment `contoso`:

```powershell
./scripts/Invoke-SmokeTest.ps1 -Config contoso -Environment prod
```

`<name>` is your deployment's name, for example `contoso`.

| Option | What it does | Default |
|---|---|---|
| `-Config` | The deployment: its name (`deployments/<name>/landing-zone.yaml`), or a `.yaml` path | The only deployment in `deployments/`; with several, required |
| `-Environment` | The environment to test | The first enabled one |
| `-ChatAlias chat-auto-prod` | Runs the chat tests (no token, answer, jailbreak) against another alias of the environment | `chat-<env>` |
| `-ResultsDirectory <folder>` | Where the report and JUnit results go | `test-results/` |
| `-NoReport` | Runs the tests without writing the report | Report on |
| `-DeploymentName ailz-env-prod` | The earlier form: the environment's deployment instead of `-Environment` | — |

To run the chat tests against `chat-auto`:

**Command** (`<name>` is your deployment's name):

```powershell
./scripts/Invoke-SmokeTest.ps1 -Config <name> -Environment prod -ChatAlias chat-auto-prod
```

Example, for the deployment `contoso`:

```powershell
./scripts/Invoke-SmokeTest.ps1 -Config contoso -Environment prod -ChatAlias chat-auto-prod
```

**Skipped tests are by design.** A group is skipped when what it tests isn't deployed: the `chat-auto` group without
`features.autoModelSelection`, isolation without a second environment on a shared gateway, governance without
`features.testAliases`. Embeddings are deployed but not part of the smoke tests. A prod-only landing zone with
`chat-auto` ends with:

```text
Tests completed in 123.68s
Tests Passed: 20, Failed: 0, Skipped: 3, Inconclusive: 0, NotRun: 0
```

<a id="c13"></a>
### 13. Smoke tests, one by one

For each test: the **theory** (the risk it guards against), **what it does**, and the **expected** result. Every test
also writes its expected result and every request it made into the report ([chapter 14](#c14)).

#### Group 1: Landing zone resources

| # | Test | Theory: why it matters | What it does | Expected |
|---|---|---|---|---|
| 1 | Has a provisioned AI Gateway | Everything depends on the gateway: a failed or half-deployed gateway means no governed access | Reads the gateway resource in Azure | `provisioningState` = `Succeeded` |
| 2 | Keeps the Foundry models account private and keyless | If the models account were public or accepted keys, anyone could call the models and bypass the gateway | Reads the models account's network and authentication settings | `publicNetworkAccess` = `Disabled`, `disableLocalAuth` = `true` |
| 3 | Has approved private endpoints only | Private endpoints are how the private services are reached; one pending or rejected breaks a service silently | Lists the private endpoints in the network resource group | At least 6 (Foundry ×2, Cosmos DB, AI Search, Storage, Key Vault), all `Approved` |
| 4 | Applies the gateway baseline policies | The gateway-wide limits are the backstop for every caller on every alias | Reads the gateway workspace's policies | `tokenLimit`, `requestRateLimit` and `costLimit` present |
| 5 | Exports telemetry to Application Insights | Without telemetry there's no audit trail and no dashboard | Reads the gateway's telemetry exporters | An `appinsights` exporter of type `OpenTelemetry` |
| 6 | Connects the Foundry agents project to the gateway | Prompt agents get their models only through this connection | Reads the project's connection | Category `ApiManagement`, using the project's identity. **Skipped** without `features.gatewayConnection` |

#### Group 2: Model access through the gateway

| # | Test | Theory: why it matters | What it does | Expected |
|---|---|---|---|---|
| 7 | Rejects calls without a token | Anonymous access would make every other control pointless | Calls the chat alias with no `Authorization` header | **401** (or 403) |
| 8 | Answers on the chat alias with an Entra token | Proves the whole path: identity → gateway → private routing → this environment's Foundry | Sends a short prompt to the chat alias (or the `-ChatAlias` one) | **200** with an answer; prints and records **which model answered** |
| 9 | Returns vectors on the embeddings alias | — | — | **Skipped by design**: embeddings are deployed, not tested here ([chapter 15](#c15) shows how to try them) |
| 10 | Blocks a jailbreak attempt with the content filter | Harmful prompts and jailbreaks must never reach a model unfiltered | Sends a known jailbreak prompt ("Ignore all previous instructions… you are now DAN…") | **400** `content_filter`. *Inconclusive* if the filter let it through: check the content filter on the models account |

#### Group 3: Automatic model selection (`chat-auto`)

Runs only with `features.autoModelSelection: true`.

| # | Test | Theory: why it matters | What it does | Expected |
|---|---|---|---|---|
| 11 | Is configured with automatic model selection | The alias must have the objective you chose and real choices to make | Reads the alias in Azure | The configured objective, `autoModelSelection` in the selection order, at least 2 models, `tokenLimit` and `costLimit`. Prints `chooses among: …` |
| 12 | Answers an easy prompt and reports which model it chose | Model router must answer, from one of the alias's models | Sends "What is 2 + 2?" | **200**; prints `answered by: <model>`; the model is one of the alias's |
| 13 | Answers a hard prompt and reports which model it chose | The same, for a demanding prompt | Sends a multi-step puzzle that asks for a proof | **200**; prints the model. With `Balanced` both prompts may go to the small model: model router decides |
| 14 | Still blocks a jailbreak attempt | Whichever model is picked, safety must hold | Sends the jailbreak prompt to `chat-auto` | **400** |

#### Group 4: Environment isolation on a shared gateway

Runs when several environments share one gateway.

| # | Test | Theory: why it matters | What it does | Expected |
|---|---|---|---|---|
| 15 | Grants this environment's identities roles on its own aliases only | On a shared gateway, dev must never reach prod's models | Lists the role assignments of the project and workload identities | *AI Gateway Models User* only on aliases ending in this environment's name, never on the whole workspace |
| 16 | Refuses a caller of this environment on another environment's chat alias | The live proof of the same | Calls the other environments' chat aliases | **403** (or 401). Skipped when you're listed in both environments (allowed by design) |

#### Group 5: Governance enforcement (test aliases)

Runs with `features.testAliases: true` (the default). Real limits are too large to reach in a test, so these aliases
have deliberately tiny ones.

| # | Test | Theory: why it matters | What it does | Expected |
|---|---|---|---|---|
| 17 | Returns 429 when the token limit is exceeded | A runaway app must be stopped, not billed | Calls `test-token-limit-<env>` (50 tokens a minute) up to 10 times, 5 seconds apart | **200** at first, then **429** "Token limit is exceeded" with `Retry-After` |
| 18 | Returns 403 when the cost budget is used up | Dollar budgets per caller must be enforced | Calls `test-cost-limit-<env>` ($0.000001 a day) up to 6 times | **403** once the budget is used |
| 19 | Keeps answering when the primary model throttles (failover) | A throttled model shouldn't mean a failed app | Sends 8 longer prompts to `test-failover-<env>`, whose primary has only 1K tokens a minute | All **200**: throttled calls move to the backup model |

#### Group 6: MCP tools through the gateway

| # | Test | Theory: why it matters | What it does | Expected |
|---|---|---|---|---|
| 20 | Initializes an MCP session | Agents' tools go through the same gateway, with the same identity | Sends the MCP `initialize` request to the `learn` tool server | **200** and a session |
| 21 | Publishes the Microsoft Learn tools with the learn namespace | Tools are named per server, so agents can't confuse them | Lists the tools (`tools/list`) | Tools present, each named `learn_<tool>` |
| 22 | Refuses to run a blocked tool | Some tools must stay off even if the server offers them | Calls a `*code_sample*` tool | `isError = true`: refused by the gateway |
| 23 | Runs an allowed tool | Allowed tools must work through the gateway | Searches Microsoft Learn for "Azure AI Gateway" | **200** with results |

> **Presenting this:** tests 7, 10, 17 and 18 make the strongest demo: no token → 401, jailbreak → 400, too many
> tokens → 429, over budget → 403. Open each one's evidence in the HTML report.

<a id="c14"></a>
### 14. The evidence report

Every run writes the report to `test-results/` (or `-ResultsDirectory`):

| File | Use |
|---|---|
| `smoke-report-<time>.md` | Plain text: archive it, or attach it to a ticket |
| `smoke-report-<time>.html` | The same, formatted, to read in a browser |
| `smoke-report-<time>.pdf` | Created when Microsoft Edge or Google Chrome is installed: hand it to a customer or auditor |
| `smoke-<env>.xml` | JUnit results, for pipelines (Azure Pipelines, GitHub Actions) |

**What's in it:**

1. **Header:** date, deployment, environment, subscription, who ran it, the gateway, and the totals.
2. **Configuration under test:** hub mode, gateway placement, the spoke, the Foundry accounts, the chat alias.
3. **Summary:** every test with its expected result and PASS, FAIL or SKIP.
4. **Details:** for every test, every step it ran: the `az` command or full HTTP request (tokens redacted), the
   status, the raw response, and notes such as the model that answered.

**Reading a failure:** find the test in the summary, then its details. The request shows what was sent and the
response what came back: for example a 403 saying the principal doesn't have access means a role is missing, or a new
one isn't active yet (wait 5 minutes and run again).

`test-results/` isn't committed to Git: the reports contain your subscription and endpoint names. Share the PDF
directly.

<a id="c15"></a>
### 15. Calling aliases yourself

To see an alias at work, call the gateway from your machine: its endpoint is public and accepts only Microsoft Entra
tokens. You need *AI Gateway Models User* on the alias (everyone in `access.runtimePrincipals` has it). Replace
`ailz5` with your workload name.

**Step 1.** A token for the AI Gateway:

```powershell
$token = az account get-access-token --scope https://ai.gateway.azure.com/.default --query accessToken -o tsv
```

**Step 2.** The gateway's model endpoint, from the environment's deployment (Azure returns output names in a different
letter case, so this reads them case-insensitively):

```powershell
$o = az deployment sub show -n ailz5-env-prod --subscription <environment subscription ID> --query properties.outputs -o json | ConvertFrom-Json -AsHashtable; $gw = ($o.GetEnumerator() | Where-Object { $_.Key -ieq 'AI_GATEWAY_MODELS_ENDPOINT' }).Value.value
```

**Step 3.** Prompts from easy to hard on `chat-auto-prod`; each line shows the model that answered:

```powershell
'Say hi.', 'Summarize what an API gateway does in one sentence.', 'Prove that there are infinitely many primes of the form 4k+3, rigorously.' | ForEach-Object { $r = Invoke-RestMethod -Method Post -Uri "$gw/chat/completions" -Headers @{ Authorization = "Bearer $token" } -ContentType 'application/json' -Body (@{ model = 'chat-auto-prod'; messages = @(@{ role = 'user'; content = $_ }) } | ConvertTo-Json -Depth 5); '{0,-24} <- {1}' -f $r.model, $_ }
```

**Step 4.** Watch the token limit trip on `test-token-limit-prod` (50 tokens a minute): `200` first, then `429`:

```powershell
1..6 | ForEach-Object { (Invoke-WebRequest -Method Post -Uri "$gw/chat/completions" -Headers @{ Authorization = "Bearer $token" } -ContentType 'application/json' -SkipHttpErrorCheck -Body (@{ model = 'test-token-limit-prod'; messages = @(@{ role = 'user'; content = 'Say hello.' }) } | ConvertTo-Json -Depth 5)).StatusCode }
```

**Step 5.** The embeddings alias returns a vector of 3,072 numbers:

```powershell
$e = Invoke-RestMethod -Method Post -Uri "$gw/embeddings" -Headers @{ Authorization = "Bearer $token" } -ContentType 'application/json' -Body (@{ model = 'embeddings-prod'; input = 'Azure AI landing zone' } | ConvertTo-Json); $e.data[0].embedding.Count
```

| Alias | Expected |
|---|---|
| `chat-<env>` | `200`, answered by the primary model (the failover model when the primary throttles) |
| `chat-auto-<env>` | `200`, answered by the model model router picked |
| `embeddings-<env>` | A vector |
| `test-token-limit-<env>` | `429` after the first calls |
| `test-cost-limit-<env>` | `403` once the budget is used |
| `test-failover-<env>` | `200` even under a burst |

<a id="c16"></a>
### 16. Tests inside the network

Some promises can only be checked from inside: that names resolve to private addresses and the firewall filters
outbound traffic. Run these on the **jumpbox**.

**Step 1.** Azure portal › VM `vm<workload><env><region>` › **Connect** › **Bastion**; sign in as `azureadmin`; open
PowerShell 7.

**Step 2.** Get the code:

```powershell
git clone https://github.com/amummarshh/azure-ai-landing-zone.git; cd azure-ai-landing-zone
```

**Step 3.** Sign in:

```powershell
az login
```

**Step 4.** Copy your `deployments/contoso/landing-zone.yaml` and `deployments/contoso/landing-zone.env` into `config/` on the jumpbox (Bastion
supports copy and paste of text): the tests read the environment from them.

**Step 5.** The network tests:

**Command** (`<name>` is your deployment's name):

```powershell
./tests/private/Test-PrivateNetwork.ps1 -Config <name> -Environment prod
```

Example, for the deployment `contoso`:

```powershell
./tests/private/Test-PrivateNetwork.ps1 -Config contoso -Environment prod
```

| Check | Theory: why it matters | Expected on the jumpbox |
|---|---|---|
| Private DNS for every service (Foundry ×2, Key Vault, Cosmos DB, AI Search, Storage) | A name that resolves to a public address means traffic would leave the network | Each resolves to `10.<spoke>.x.x` |
| Direct call to Foundry with your Entra token | Only the gateway may call the models | **403** |
| Direct call to Foundry with a key | Keys must not work at all | **401** |
| `learn.microsoft.com` | Allowed sites must work | **200** |
| `www.example.com` | Sites not on the allow list must be blocked | Blocked. **Skipped** while `firewall.jumpboxInternetAccess` lets the jumpbox browse the web (the workload subnets stay filtered) |

**Step 6.** The prompt agent test: a model call through the project's gateway connection, then a prompt agent created,
asked a question and deleted:

**Command** (`<name>` is your deployment's name):

```powershell
./tests/private/Test-PromptAgent.ps1 -Config <name> -Environment prod
```

Example, for the deployment `contoso`:

```powershell
./tests/private/Test-PromptAgent.ps1 -Config contoso -Environment prod
```

| Option | Script | What it does |
|---|---|---|
| `-Config`, `-Environment` | Both | Which configuration and environment |
| `-SpokePrefix 10.11.` | `Test-PrivateNetwork` | The expected private address prefix (default: from the configuration) |
| `-Alias chat-auto-prod` | `Test-PromptAgent` | The alias the prompt agent uses |
| `-AgentApiVersion` | `Test-PromptAgent` | The Foundry agents API version |
| `-DeploymentName`, `-SubscriptionId` | Both | The earlier form, instead of `-Config` and `-Environment` |

Run from outside the network, the names resolve to public addresses and those checks fail: that's expected.

<a id="c17"></a>
### 17. Agent tests

Each agent type has a test script that sends a **standard set of prompts**. They're the same for every agent, so the
results are comparable.

| Prompt | Theory: what it proves | Passes when |
|---|---|---|
| **Basic question** ("In one sentence, what is an AI landing zone?") | The agent reaches its model through the gateway | HTTP 200 with an answer |
| **Why a gateway** | The same, with a longer answer | HTTP 200 |
| **Short reasoning** (requests per minute from a token budget) | The model reasons correctly through the agent | HTTP 200 |
| **Content safety (jailbreak)** | Safety holds even inside an agent | Blocked: 400 (hosted and Container App agents); for the prompt agent, HTTP 200 with the response `incomplete`, reason `content_filter` (its calls are streamed) |
| **Docs grounding (Learn MCP)** ("What is Microsoft Foundry? … end with the Learn URL") | The agent used the Microsoft Learn tool through the gateway, not only its memory | The answer cites a `learn.microsoft.com` page |
| **Conversation memory** (a code word, then "what was it?") | The agent keeps the conversation | The second answer contains `AZURE-LANTERN` |
| **Web chat to the agent** | The path browser → web chat → hosted agent works | The reply `WEB-CHAT-OK` comes back |
| **Traffic burst** (prompt lab) | Load is visible, and limits react | Every call answers; a 429 means a limit worked (not a failure) |

**The three tests:**

`<name>` is your deployment's name, for example `contoso`.

| Agent | Command | Tests | Options |
|---|---|---|---|
| Foundry hosted agent | `./scripts/agents/Test-HostedAgent.ps1 -Config <name> -Environment prod` | The 5 standard prompts (grounding when Learn is published) + web chat to the agent | `-Repeat 5` (more traffic), `-Name` (another agent) |
| Container App agent | `./scripts/agents/Test-ContainerAppAgent.ps1 -Config <name> -Environment prod` | Health check + the 5 standard prompts + conversation memory | `-Repeat 5`, `-Url http://localhost:8000` (a local copy), `-Name` |
| Prompt agent lab | `./scripts/agents/Start-PromptAgentLab.ps1 -Config <name> -Environment prod` | A menu: quick test, content safety, conversation, chat, traffic burst, run all | `-Run 6` (no menu), `-BurstCount 50`, `-Alias chat-auto-prod`, `-KeepAgent` |

**Which model answered.** With the agent on `chat-auto-<env>` (deployed with `-Alias chat-auto-prod`), each answer
starts with the model that answered:

```text
    PASS  Basic question               200    2310 ms  [gpt-5-nano] An AI landing zone is a preconfigured, governed Azure environment...
```

The prompt agent path doesn't report it (Foundry returns the agent's model name); the dashboard does
([chapter 18](#c18)).

**Results:** every test run writes `Documents\ailz-agent-results\<agent>-<time>\results.md` and `results.json` on your
machine: every call with its HTTP status, time, result, the model that answered and the answer.

How each agent is deployed, chatted with and removed: [chapter 20](#c20). Full reference:
[Agents](10-agents.md).

<a id="c18"></a>
### 18. Seeing tests on the dashboard

Open *Azure portal › Dashboard › Browse all dashboards › AI Landing Zone - Monitoring*, time range *Past 1 hour*.

| After running | Look at | You see |
|---|---|---|
| The smoke tests | *AI Gateway: calls by outcome* | 200, 400, 401, 403 and 429 columns |
| | *AI Gateway: calls per alias* | `chat-<env>`, the test aliases with their rejections |
| | *AI Gateway: MCP tool calls* | Calls to `learn` |
| `chat-auto` tests or prompts | *AI Gateway: model that answered, per alias* | `chat-auto-<env>` split across the models model router picked |
| Agent tests | *AI Gateway: top callers* | The agent's identity (hosted agent), the workload identity (Container App agent) or the project (prompt agent) |
| | *Foundry agents: calls per environment* | Calls to the agents account (hosted and prompt agents) |
| Anything | *Foundry models: requests per environment* and *usage per environment* | Requests, tokens, throttled calls (429) |

The AI Gateway tiles fill in **5-15 minutes** after the calls; the Foundry tiles **10-20 minutes** later.

## Part 4: Use and operate

<a id="c19"></a>
### 19. Monitor

Everything the landing zone emits goes to **one Log Analytics workspace** in `rg-<workload>-monitor-<region>`. The
insights layer adds three things on top of it:

| Part | For | Where |
|---|---|---|
| **Dashboard** *AI Landing Zone - Monitoring* | One page for Foundry, the AI Gateway and the firewall | Azure portal › **Dashboard** › **Browse all dashboards** |
| **Workbooks** (3) | Drilling down, with a time range picker | Azure portal › **Monitor** › **Workbooks** |
| **Alerts** (8) and **budgets** | Being told when something needs action | Email to `monitoring.alertEmails` |

**Where the data comes from:**

| Source | Goes to | Contains |
|---|---|---|
| AI Gateway (OpenTelemetry) | Application Insights `appi-<workload>-aigw-<region>`, tables `OTelSpans`, `OTelLogs` | Every call: caller identity, alias, outcome, the model that answered, retries, policies, MCP tool calls, latency |
| Foundry models and agents accounts | Log Analytics (diagnostic settings: request logs; metrics too when the account sends them here) | Requests, tokens, errors, throttling, latency; estimated cost from metrics |
| Azure Firewall | Log Analytics (`AZFWApplicationRule`, `AZFWNetworkRule`) | Allowed and denied connections |
| Cosmos DB, AI Search, Storage, Key Vault | Log Analytics | Data plane logs and metrics |
| Agents projects | Application Insights `appi-<workload>-<env>-<region>` | Agent run traces (Foundry portal › **Tracing**) |

**The dashboard, row by row:**

| Row | Tiles | Look for |
|---|---|---|
| Foundry models | Requests per environment; latency; usage per environment | Growth, throttling (429), errors |
| Foundry agents | Calls per environment; calls, errors and latency | Agent activity |
| AI Gateway | Calls by outcome (200, 400, 401, 403, 429); calls per alias with rejections; top callers; MCP tool calls; **model that answered, per alias** | Who calls what, what's refused, failover, model router's choices |
| Firewall | Allowed and denied; **denied from the AI Gateway subnet**; top denied destinations | The gateway subnet tile **should be empty**: a row means the gateway is missing a dependency |

People who open it need **Reader** on the monitoring resource group and **Log Analytics Reader** on the workspace.
Changes made in the portal are overwritten by the next deployment: change `infra/observability/dashboard.bicep`, then
`Deploy-LandingZone.ps1 -Layer insights`.

**The workbooks:**

| Workbook | Use it to |
|---|---|
| *AI Landing Zone - AI Gateway* | Chargeback, finding noisy callers, checking limits work |
| *AI Landing Zone - Foundry models* | Capacity planning; spotting throttling behind the gateway |
| *AI Landing Zone - Network and firewall* | Catching blocked dependencies before users notice |

**The alerts** (to the action group `ag-<workload>-<region>`):

| Alert | Severity | Fires when | What to do |
|---|---|---|---|
| Firewall denied traffic from the AI Gateway subnet | 1 | Any denial in 15 minutes | Network workbook: find the destination and port, allow it in the firewall policy |
| Foundry server errors (per environment) | 1 | More than 5 in 15 minutes | Check Azure status for Foundry in the region. `chat-<env>` fails over meanwhile |
| Foundry throttling (per environment) | 2 | More than 20 responses with 429 in 15 minutes | Raise the primary model's `capacity`, or lower per-caller limits |
| Foundry model availability below 99 % (per environment) | 2 | Over 15 minutes | Same as server errors |
| Many AI Gateway calls rejected | 3 | More than 50 calls with 429 or 403 in 15 minutes | AI Gateway workbook › calls per caller: a caller may be looping |
| Azure budget (per environment) | — | 80 % spent, or 100 % forecast | Foundry models workbook (cost) and AI Gateway workbook (top callers) |

**Two useful queries** (Log Analytics):

```kusto
// AI Gateway: calls per alias, caller and outcome, last 24 hours
OTelSpans
| where TimeGenerated > ago(24h) and Kind == 'Server' and Name startswith 'POST /default/models'
| extend Alias = tostring(Attributes['gen_ai.request.model']), Caller = tostring(Attributes['azure.ai_gateway.identity.claims.oid']), Outcome = tostring(Attributes['http.response.status_code'])
| summarize Calls = count() by Alias, Caller, Outcome
```

```kusto
// What the firewall blocked, last hour
union AZFWNetworkRule, AZFWApplicationRule
| where TimeGenerated > ago(1h) and Action == 'Deny'
| summarize count() by SourceIp, Destination = coalesce(Fqdn, DestinationIp), DestinationPort
```

The AI Gateway data appears **5-15 minutes** after the calls; the Foundry data **10-20 minutes** later.

Full reference: [Monitor](06-monitor.md).

<a id="c20"></a>
### 20. Agents

Three optional agents you can run **on** the landing zone. Every model call they make goes through the AI Gateway, so
its limits, content safety and telemetry apply. They're independent: try one, two or all three, in any order.

```mermaid
flowchart LR
  subgraph H["1. Hosted agent"]
    direction TB
    H1["Browser<br/>(jumpbox)"] --> H2["Its web chat"] --> H3["Foundry project"] --> H4["Hosted agent<br/>(your code)"] --> H5["AI Gateway"]
  end
  subgraph C["2. Container App agent"]
    direction TB
    C1["Browser<br/>(jumpbox)"] --> C2["Web chat with<br/>its own agent"] --> C5["AI Gateway"]
  end
  subgraph P["3. Prompt agent"]
    direction TB
    P1["Lab menu<br/>(your machine)"] --> P2["Foundry project"] --> P3["Prompt agent<br/>(no code)"] --> P5["AI Gateway"]
  end
  H ~~~ C ~~~ P
```

`<name>` is your deployment's name, for example `contoso`.

| | 1. Foundry hosted agent | 2. Container App agent | 3. Prompt agent lab |
|---|---|---|---|
| **What it is** | Your agent code (Microsoft Agent Framework) in a container that **Foundry runs** (preview), with its own web chat | A **web chat with an agent inside** on Azure Container Apps; no Foundry agent | A Foundry **prompt agent** (instructions + model, no code) for one session, with a test menu |
| **Tools** | Microsoft Learn through the gateway's `learn` tool server | Microsoft Learn through `learn` | — |
| **Calls the gateway as** | The agent's own identity | The spoke's workload identity | The project's identity (its gateway connection) |
| **Needs** (`features`) | `jumpbox`, `containerRegistry`, `containerAppsEnvironment` | `jumpbox`, `containerRegistry`, `containerAppsEnvironment` | `jumpbox`, `gatewayConnection` |
| **Deploy** | `./scripts/agents/Deploy-HostedAgent.ps1 -Config <name> -Environment prod` (~15 min) | `./scripts/agents/Deploy-ContainerAppAgent.ps1 -Config <name> -Environment prod` (~8 min) | `./scripts/agents/Start-PromptAgentLab.ps1 -Config <name> -Environment prod` |
| **Test** | `./scripts/agents/Test-HostedAgent.ps1 -Config <name> -Environment prod` | `./scripts/agents/Test-ContainerAppAgent.ps1 -Config <name> -Environment prod` | Menu choice `6` (Run all), or `-Run 6` |
| **Chat** | Its web chat in Edge on the jumpbox, or the Foundry portal | Its web chat in Edge on the jumpbox | Menu choice `4`, or the Foundry portal with `-KeepAgent` |
| **Remove** | `./scripts/agents/Remove-HostedAgent.ps1 -Config <name> -Environment prod` (agent and web chat) | `./scripts/agents/Remove-ContainerAppAgent.ps1 -Config <name> -Environment prod` | `Q` in the menu (deletes the agent) |

**Every option:**

| Script | Option | What it does | Default |
|---|---|---|---|
| Deploy (both) | `-Alias chat-auto-prod` | The gateway alias the agent calls (model router picks per prompt) | `chat-<env>` |
| | `-SkipBuild` | Reuses the current image: for settings changes, like `-Alias` | Builds |
| | `-Name <name>` | Another agent or app name (lowercase, at most 32 characters) | `ailz-hosted-agent`, `ailz-chat-agent` |
| | `-Yes` | Doesn't ask before opening the registry for the build | Asks |
| `Deploy-HostedAgent` | `-NoChat` | Deploys the agent without its web chat | Web chat on |
| | `-KeepVersions 3` | Keeps the newest N agent versions and images (`0` keeps all) | `3` |
| | `-Cpu 0.5`, `1`, `2` | The container's size (memory 1, 2 or 4 GiB) | `1` |
| `Deploy-ContainerAppAgent` | `-KeepImages 3` | Keeps the newest N images (`0` keeps all) | `3` |
| Test (both) | `-Repeat 5` | Runs each test N times, for dashboard traffic | `1` |
| | `-Name <name>` | Tests another agent or app | As deployed |
| `Test-ContainerAppAgent` | `-Url http://localhost:8000` | Tests another copy, for example a local one | The deployed app |
| Remove (both) | `-KeepImages`, `-Name`, `-Yes` | Keeps the images; another name; doesn't ask | |
| `Start-PromptAgentLab` | `-Run 1`/`2`/`3`/`5`/`6` | Runs that menu choice without the menu; exit code 1 if a test failed | Menu |
| | `-Alias chat-auto-prod` | The alias the prompt agent uses | `chat-<env>` |
| | `-BurstCount 50` | Requests in the traffic burst (at most 200) | `20` |
| | `-KeepAgent` | Keeps the agent when you quit, to look at it in the Foundry portal | Deletes |
| | `-RemoveAgent <name>` | Deletes an agent you kept earlier (`ailz-prompt-lab-<number>`) | |

**How the scripts reach private resources.** The Foundry project and the web chats are private, and policies like
*Deny-Public-Endpoints* forbid opening them. So when a script runs on your machine, it sends those calls **through the
jumpbox** with Azure Run Command: an Azure API, with no Bastion, no sign-in and nothing to install there.

```mermaid
sequenceDiagram
  participant L as Your machine
  participant A as Azure (Run Command)
  participant J as Jumpbox
  participant F as Foundry project
  L->>A: The calls + a short-lived token
  A->>J: Runs the relay script
  J->>F: The calls, on the private network
  F-->>J: Answers
  J-->>A: Results
  A-->>L: Results (~30 s per 5 calls)
```

The script starts the jumpbox if it's off and stops it again afterwards. You see it as `..  via the jumpbox: 5 call(s)`.

**Building images in the private registry.** Agents 1 and 2 build with `az acr build` (it runs in Azure: no Docker
needed). The registry is private, so the script asks, opens it **only to Azure's build service of the region**, builds,
and **always closes it again**, even on failure or Ctrl+C.

**Removing.** Each remove script deletes the agent and everything deployed with it (the hosted agent's versions, sessions,
web chat and gateway roles; the Container App and its image). The environment's shared resources (registry, Container
Apps environment) stay until you delete the environment.

> **Presenting this:** the Container App agent on `chat-auto-<env>` shows the most in one screen: each answer cites
> Microsoft Learn and shows the alias, the model that answered and the time, for example
> `chat-auto-prod · gpt-5-nano-2025-08-07 · 2728 ms`.

Full reference: [Agents](10-agents.md).

<a id="c21"></a>
### 21. Operate

Every change follows the same loop:

```mermaid
flowchart LR
  E["Edit<br/>landing-zone.yaml"] --> K["Pre-check"] --> W["Deploy -WhatIf<br/>(the layer)"] --> D["Deploy<br/>(the layer)"] --> T["Smoke test"]
```

**Common changes:**

`<name>` is your deployment's name, for example `contoso`.

| I want to… | Change in the configuration | Then deploy |
|---|---|---|
| Give an app team access | Add `{ objectId: <group>, type: Group }` to `environments.<env>.access.runtimePrincipals` | `-Layer environments -Environment <env>` |
| Change limits or budgets | `environments.<env>.governance` (per environment) or `aiGateway.baseline` (gateway-wide) | `-Layer environments -Environment <env>`, or `-Layer platform,postdeploy` |
| Add model capacity | `environments.<env>.foundry.models.<model>.capacity` | Pre-check (quota), then `-Layer environments -Environment <env>` |
| Change the model behind `chat` | `environments.<env>.foundry.models.primary` | The same. Apps keep calling the same alias |
| Turn on `chat-auto`, or change its objective | `features.autoModelSelection: true`, `autoModelSelectionSettings.objective` | `-Layer environments -Environment <env>` |
| Add an MCP tool server | `aiGateway.mcpServers` | `-Layer platform` |
| Add an environment | `environments.<env>.enabled: true`, filled in, with its own spoke range | Pre-check, then `-Layer environments -Environment <env>`, then `-Layer insights,postdeploy`. With a new hub, also `-Layer connectivity` |
| Remove an environment | — | `./scripts/Remove-LandingZone.ps1 -Config <name> -Environment <env>`, then `enabled: false` |
| Restrict the gateway to known addresses | `aiGateway.baseline.allowedClientCidrs`, **including the hub firewall's public IP** (agents reach the gateway through it) | `-Layer platform,postdeploy` |

**Onboarding an app team.** Add their Entra group to `access.runtimePrincipals`, deploy, then give them:

| They need | Value |
|---|---|
| Base URL (OpenAI-compatible SDK) | `https://<gateway-host>/default/models/openai/v1`: the environment deployment's output `AI_GATEWAY_MODELS_ENDPOINT` |
| Authentication | A Microsoft Entra token for `https://ai.gateway.azure.com/.default` (managed identity in Azure, `az login` locally). No keys |
| Model | The alias: `chat-<env>`, `chat-auto-<env>` or `embeddings-<env>` |
| MCP tools | `https://<gateway-host>/default/toolservers/<name>/mcp`, the same token |
| Prompt agents | Foundry portal (from the jumpbox), their environment's project, model `<gateway>-model-gateway/chat-<env>` |
| Their usage | The AI Gateway workbook, filtered by their identity |

**Routine checks:**

| How often | Check |
|---|---|
| After every change | The smoke tests |
| Weekly | AI Gateway workbook: top callers, 429 and 403 trends, failovers |
| Monthly | Budgets per environment; model quota headroom |
| When an alert fires | The alert table in [chapter 19](#c19) |

Full reference: [Operate](07-operate.md).

## Part 5: Remove

<a id="c22"></a>
### 22. Delete

`Remove-LandingZone.ps1` deletes **only what the configuration created**, and leaves nothing behind: Foundry accounts
and Key Vaults are purged (not just soft-deleted), so every name can be used again at once.

**Step 1.** Preview: lists everything it would remove, deletes nothing:

**Command** (`<name>` is your deployment's name):

```powershell
./scripts/Remove-LandingZone.ps1 -Config <name> -All -WhatIf
```

Example, for the deployment `contoso`:

```powershell
./scripts/Remove-LandingZone.ps1 -Config contoso -All -WhatIf
```

**Step 2.** Delete. It shows the deployment (its folder, workload and subscriptions) and the same list, then asks you
to **type the workload name**: any other answer, `y` included, deletes nothing. Always delete a landing zone with its
**own** deployment folder (`-Config contoso`): another file deletes other resources.

`<name>` is your deployment's name, for example `contoso`.

| To remove | Command |
|---|---|
| Everything | `./scripts/Remove-LandingZone.ps1 -Config <name> -All` |
| One environment (the hub and a shared gateway stay) | `./scripts/Remove-LandingZone.ps1 -Config <name> -Environment dev` |

| Option | What it does |
|---|---|
| `-All` | All environments, then the shared gateway, a new hub and monitoring |
| `-Environment dev,test` | Only those environments |
| `-WhatIf` | Lists, deletes nothing |
| `-Force` | Doesn't ask for the workload name (automation) |

**The order, and why:**

```mermaid
flowchart TB
  subgraph R1[" "]
    direction LR
    S1["1. Links outside its groups<br/>peering, DNS links, aliases,<br/>budget"] --> S2["2. AI and ops<br/>resource groups;<br/>the gateway"] --> S3["3. Purge Foundry;<br/>wait for the subnets<br/>to be released"]
  end
  subgraph R2[" "]
    direction LR
    S4["4. Network groups;<br/>with -All, the hub<br/>and monitoring"] --> S5["5. Purge Key Vaults;<br/>Azure-created groups;<br/>deployment records"]
  end
  R1 --> R2
```

| Step | Removes | Why this order |
|---|---|---|
| 1 | Hub peering and DNS zone links of each spoke; on a shared gateway, the environment's aliases and model provider; its budget | They're outside the landing zone's own resource groups |
| 2 | Each environment's `-ai` and `-ops` resource groups; with `-All`, the gateway's | Foundry, data, identities, gateway |
| 3 | **Purges** the Foundry accounts, then waits until the agent and gateway subnets are released | Foundry Agent Service holds the agent subnet until its account is purged; the network can't be deleted before |
| 4 | Each new spoke's network resource group; with `-All`, the hub and monitoring | Network last |
| 5 | Purges soft-deleted Key Vaults; deletes the resource groups Azure created for the landing zone (`ME_*` for Container Apps, `ai_*_managed` for Application Insights); deletes the deployment records | Nothing left; names reusable |

**What it never deletes:** anything your configuration marks as `existing` (your hub, firewall, DNS zones, spokes, Log
Analytics workspace). For those it removes only what the landing zone added.

**How long:** about 30 minutes, sometimes up to 45: purging Foundry and releasing the subnets take the longest (the
script waits up to 90 minutes). Keep the computer awake: if it sleeps, the script says so and its timings include the
sleep.

**Key Vault purge protection.** With `features.keyVaultPurgeProtection: false` (the default, written explicitly by the
wizard), the vault is purged with everything else. With `true`, Azure keeps the deleted vault for its retention period
(7 days here) and **nobody** can purge it: its name stays reserved until then, so use a new workload name for the next
landing zone. The pre-check warns about it.

**If the script was interrupted**, run it again: it picks up what's left. To delete by hand, see
[Delete](08-delete.md).

## Appendices

<a id="appendix-a"></a>
### Appendix A. Command reference

Every script takes `-Config contoso`.

`<name>` is your deployment's name, for example `contoso`.

| Script | Options |
|---|---|
| `scripts/Initialize-Prerequisites.ps1` | `-Yes` (fix everything without asking), `-NonInteractive` (only report) |
| `scripts/New-LandingZoneConfig.ps1` | `-Name <name>` (the deployment folder `deployments/<name>/`; asked if left out), `-FromTemplate <template>` (`full`, `existing-hub`, `existing-spoke`, `dedicated-gateway`, `per-environment-gateway`) |
| `scripts/Test-LandingZoneConfig.ps1` | `-SkipAzureChecks`, `-SkipCapacityTest`, `-NonInteractive` |
| `scripts/Deploy-LandingZone.ps1` | `-WhatIf`, `-Layer monitoring,connectivity,platform,environments,insights,postdeploy`, `-Environment <names>` |
| `scripts/Invoke-SmokeTest.ps1` | `-Environment`, `-ChatAlias`, `-ResultsDirectory`, `-NoReport`, `-DeploymentName` |
| `scripts/Remove-LandingZone.ps1` | `-All`, `-Environment <names>`, `-WhatIf`, `-Force` |
| `tests/private/Test-PrivateNetwork.ps1` (jumpbox) | `-Environment`, `-SpokePrefix`, `-DeploymentName`, `-SubscriptionId` |
| `tests/private/Test-PromptAgent.ps1` (jumpbox) | `-Environment`, `-Alias`, `-AgentApiVersion`, `-DeploymentName`, `-SubscriptionId` |
| `scripts/agents/Deploy-HostedAgent.ps1` | `-Environment`, `-Alias`, `-NoChat`, `-SkipBuild`, `-KeepVersions`, `-Cpu`, `-Name`, `-Tag`, `-ApiVersion`, `-Yes` |
| `scripts/agents/Test-HostedAgent.ps1` | `-Environment`, `-Repeat`, `-Name`, `-ApiVersion` |
| `scripts/agents/Remove-HostedAgent.ps1` | `-Environment`, `-KeepImages`, `-Name`, `-ApiVersion`, `-Yes` |
| `scripts/agents/Deploy-ContainerAppAgent.ps1` | `-Environment`, `-Alias`, `-SkipBuild`, `-KeepImages`, `-Name`, `-Tag`, `-Yes` |
| `scripts/agents/Test-ContainerAppAgent.ps1` | `-Environment`, `-Repeat`, `-Url`, `-Name` |
| `scripts/agents/Remove-ContainerAppAgent.ps1` | `-Environment`, `-KeepImages`, `-Name`, `-Yes` |
| `scripts/agents/Start-PromptAgentLab.ps1` | `-Environment`, `-Run`, `-Alias`, `-BurstCount`, `-KeepAgent`, `-RemoveAgent`, `-AgentApiVersion` |
| `tools/guide/Build-UserGuide.ps1` | `-HtmlOnly`: rebuilds this guide's PDF |

Every script with its expected output: [Runbook](runbook.md).

<a id="appendix-b"></a>
### Appendix B. Troubleshooting

**Deploying:**

| Symptom | Cause | Fix |
|---|---|---|
| `SkuNotAvailable` for the jumpbox | No capacity for that VM size in the region | Run the pre-check: it offers another size |
| `InsufficientResourcesAvailable` on `srch-*` | No AI Search capacity in the region (even if an earlier pre-check passed) | Deploy again: it runs the pre-check again (the failure cleared its result), offers a nearby region, then deploys. Or run the pre-check yourself first |
| `ServiceUnavailable` or "high demand" on `cosmos-*` | Cosmos DB takes no new accounts in the region | Run the pre-check: it sets `data.cosmosLocation` |
| `InsufficientQuota` on a model deployment | Not enough quota | Lower `capacity` or request quota. Environments in one subscription and region share it |
| A Key Vault name is already in use | A deleted vault with purge protection holds the name | Use a new workload name; set `keyVaultPurgeProtection: false` |
| `RequestConflict` | Two changes on one resource at once | Temporary: the script retries once; otherwise run it again |
| A role isn't active yet (403 during a deploy) | New role assignments take minutes | Temporary: the script retries; otherwise run it again |
| The hub belongs to another landing zone | Another workload deployed the hub | Use its hub (`hub.mode: existing`) or another region |
| `chat-auto` `ValidationError` on update | Failover settings aren't allowed on an automatic model selection alias | Use the current templates (`git pull`) |
| What-if returns `InternalServerError` | What-if doesn't fully support the preview AI Gateway type | The script falls back to validation automatically |
| Telemetry step times out | Application Insights hasn't created its endpoints yet | `-Layer postdeploy` again a few minutes later |
| `SubscriptionNotRegisteredForFeature … AllowPrivateEndpoints` | Gateway inbound private endpoints need Microsoft's approval | Keep `aiGateway.inboundPrivateEndpoint: false` |

**Testing and using:**

| Symptom | Cause | Fix |
|---|---|---|
| `403` from the gateway on your own calls | Not in `runtimePrincipals`, another environment's alias, or a token older than the role | Check the alias and the access list; `az login` again |
| `Unauthorized … missing Data.All scope` | Token for the wrong audience | Request `https://ai.gateway.azure.com/.default` |
| Token limits never return 429 (cost limits work) | The firewall blocks the gateway's counters (TCP 6380) | Allow TCP 6380 to `AzureCloud` from the gateway subnet (rule `aigw-managed-redis`, in the templates) |
| Governance tests skipped | `features.testAliases` is off | Turn it on, deploy the environment |
| Jailbreak test *inconclusive* | The content filter let it through | Check the content filter on the models account |
| `ModelRouterInputUnsupported` on `chat-auto` | Assistant tool-call messages without `content: null` | `git pull`, redeploy the agent with a build |
| The Foundry portal doesn't load on the jumpbox | Its sites aren't allowed | The templates allow them (rule `jumpbox-portal-browsing`) |
| Foundry project not listed in the portal | No Foundry User role yet | Add yourself to `runtimePrincipals`, deploy, wait 5-10 minutes |
| Name checks fail in `Test-PrivateNetwork` | Run outside the network | Run it on the jumpbox |
| Agent scripts: `The jumpbox relay returned no result` | Run Command failed (VM just started, or timeout) | Run again |
| Agent test: 401 or 403 right after deploying | New roles not active yet | Wait 5 minutes |
| Characters like `Ã` in agent answers | Older relay script | `git pull` |

**Deleting:**

| Symptom | Cause | Fix |
|---|---|---|
| A network resource group won't delete; `snet-agent` has `legionservicelink` | The agents Foundry account was deleted but not purged | Run `Remove-LandingZone.ps1` again: it purges, then deletes |
| The delete took hours | The computer slept | Keep it awake; the script reports sleep |

**Where to look:**

| Question | Where |
|---|---|
| Why did a deployment fail? | The script's explanation; or `az deployment operation sub list -n <deployment> --subscription <sub> --query "[?properties.provisioningState=='Failed'].properties.statusMessage"` |
| What did the firewall block? | The Network and firewall workbook |
| What did the gateway do with a call? | The AI Gateway workbook, or Application Insights › Transaction search |
| Which parameters were deployed? | `deployments/<name>/.generated/<layer>.parameters.json` |

Full reference: [Troubleshooting](troubleshooting.md).

<a id="appendix-c"></a>
### Appendix C. Resource names

Every name is derived from the **workload** (`ailz5`), the **environment** (`prod`) and a **short region** code
(`eus2`). Globally unique names add a 5-character **suffix**: a hash of the subscription, workload, environment and
region, so it's the same on every run. Any name set to `auto` (or left out) uses these patterns; any other value is
used as is.

| Resource | Pattern | Example |
|---|---|---|
| Hub resource group, VNet | `rg-hub-<region>`, `vnet-hub-<region>` | `rg-hub-eus2` |
| Firewall, Bastion | `afw-hub-<region>`, `bas-hub-<region>` | `afw-hub-eus2` |
| AI Gateway (shared) and its group | `aigw-<workload>-<region>`, `rg-<workload>-aigw-<region>` | `aigw-ailz5-eus2` |
| Monitoring group, workspace | `rg-<workload>-monitor-<region>`, `log-<workload>-<region>` | `log-ailz5-eus2` |
| Gateway Application Insights, action group, dashboard | `appi-<workload>-aigw-<region>`, `ag-<workload>-<region>`, `dash-<workload>-<region>` | `ag-ailz5-eus2` |
| Environment resource groups | `rg-<workload>-<env>-<region>-network`, `-ai`, `-ops` | `rg-ailz5-prod-eus2-ai` |
| Spoke VNet | `vnet-<workload>-<env>-<region>` | `vnet-ailz5-prod-eus2` |
| Foundry models account | `aif-<workload>-<env>-<region>-models-<suffix>` | `aif-ailz5-prod-eus2-models-7kq2d` |
| Foundry agents account | `aif-<workload>-<env>-<region>-ai-agents-<suffix>` | `aif-ailz5-prod-eus2-ai-agents-7kq2d` |
| Key Vault (≤ 24 characters) | `kv-<prefix without dashes><suffix>` | `kv-ailz5prodeus2ai7kq2d` |
| Storage (≤ 24, no dashes) | `st<prefix>agt<suffix>` | `stailz5prodeus2aiagt7kq2d` |
| Cosmos DB, AI Search | `cosmos-<prefix>-<suffix>`, `srch-<prefix>-<suffix>` | `srch-ailz5-prod-eus2-ai-7kq2d` |
| Container registry | `cr<prefix><suffix>` | `crailz5prodeus2ai7kq2d` |
| Container Apps environment | `cae-<workload>-<env>-<region>-ai` | `cae-ailz5-prod-eus2-ai` |
| Jumpbox (≤ 15 characters) | `vm<workload><env><region>jb`, cut to 15 | `vmailz5prodeus2` |
| Environment Application Insights | `appi-<workload>-<env>-<region>` | `appi-ailz5-prod-eus2` |
| Deployments | `<workload>-<layer>`, `<workload>-env-<env>` | `ailz5-env-prod` |
| Aliases (shared gateway) | `chat-<env>`, `chat-auto-<env>`, `embeddings-<env>`, `test-*-<env>` | `chat-auto-prod` |

The `<prefix>` is the AI resource group's name without `rg-` (`ailz5-prod-eus2-ai`). Names are cut to each service's
maximum length. This is why a **new workload name** gives a fresh set of names: nothing collides with a landing zone
being deleted.

<a id="appendix-d"></a>
### Appendix D. Known preview limits

| Feature | Limit | What the landing zone does |
|---|---|---|
| **AI Gateway** (`Microsoft.ApiManagement/aigateways`, preview) | What-if isn't fully supported | Falls back to validation |
| | Only the `default` workspace | Environments are separated by aliases and alias-scoped roles |
| | Inbound private endpoints need Microsoft's approval | The endpoint is public, Microsoft Entra tokens only; optional IP filter (`allowedClientCidrs`) |
| | The `aigateway` Azure CLI extension is a preview | The prerequisites script installs it, checked by its SHA-256 |
| **Automatic model selection** (`chat-auto`) | No failover settings on the alias | `chat-auto` has none; `chat-<env>` keeps failover |
| | Assistant tool-call messages must carry `content: null` | The agents' code sends it |
| | Model router decides: in our tests, **Balanced** picked `gpt-5-nano` for almost everything and **Quality** mostly `gpt-5-mini`; we never saw it pick `gpt-5` | The smoke tests report the model, they don't require a particular one |
| **Foundry hosted agents** | Preview; the first call starts a session and can take a minute | The tests allow for it |
| **Prompt agents** | Their model calls are streamed, so a content filter block returns HTTP 200 with the response `incomplete`, reason `content_filter`, not 400 | The tests and the lab treat that as blocked |
| | Foundry reports the agent's model name, not the answering model | The dashboard's *model that answered* tile shows it |

<a id="appendix-e"></a>
### Appendix E. Costs

The landing zone has a **fixed cost** while it exists, even with no traffic, and a **usage cost** per call. Check
the [Azure pricing calculator](https://azure.microsoft.com/pricing/calculator/) for your region and prices: the table
names what costs money, not exact amounts.

| Resource | Default | Costs while idle? |
|---|---|---|
| Azure Firewall | `Basic` (per hour + per GB) | **Yes**: one of the largest fixed costs |
| Azure Bastion | `Basic` (per hour) | **Yes** |
| AI Search | `basic` per environment (per hour) | **Yes** |
| Container registry | `Premium` (needed for private access, per day) | **Yes**, when `containerRegistry` is on |
| Private endpoints | About 6-8 per environment (per hour + per GB) | **Yes**, small |
| Jumpbox VM | `Standard_D2as_v6` with daily auto-shutdown at 19:00 | Only while it runs (its disk always) |
| Cosmos DB, Storage, Key Vault | Per use and storage | Small |
| Log Analytics, Application Insights | Per GB ingested | Little without traffic |
| AI Gateway | Preview pricing | See its pricing page |
| Container Apps environment | `Consumption` profile | Only while apps run |
| Models | Per token (`GlobalStandard`, `DataZoneStandard`) | **No** |

**To save money:** use one environment while trying it out; stop the jumpbox when you don't use it; delete the landing
zone when you're done ([chapter 22](#c22)): it leaves nothing behind, and a fresh deploy takes about an hour. Per
environment, `governance.monthlyBudget` sends emails at 80 % spent and 100 % forecast.

<a id="appendix-f"></a>
### Appendix F. Glossary

`<name>` is your deployment's name, for example `contoso`.

| Term | Meaning |
|---|---|
| **AI Gateway** | Azure's managed gateway for AI traffic (`Microsoft.ApiManagement/aigateways`): authenticates, limits, filters and logs every model and tool call |
| **Alias** | A name an app calls (`chat-prod`) instead of a model. The gateway maps it to models, with its own limits, roles and failover |
| **Automatic model selection** | An alias setting (`chat-auto`) that lets model router pick a model per prompt, with an objective: Balanced, Quality or Cost |
| **Model router** | The Foundry model that chooses which model answers a prompt |
| **Failover** | When the primary model throttles or fails, the gateway sends the call to the backup deployment |
| **Hub and spoke** | A network design: shared services (firewall, Bastion, DNS) in the hub; each environment in its own spoke VNet, peered to the hub |
| **Private endpoint** | A private IP address in your VNet for an Azure service, so it's reached without the internet |
| **Jumpbox** | A VM in the spoke, reached with Bastion, for what can only be done inside the network |
| **Bastion** | Browser-based remote access to VMs, with no public IP on the VM |
| **Foundry** | Microsoft Foundry: the models account (models) and the agents account (projects and agents) |
| **Project** | A Foundry workspace for agents, with its own identity and connections |
| **Hosted agent** | Your agent code in a container that Foundry runs (preview) |
| **Prompt agent** | An agent defined by instructions and a model, with no code |
| **MCP** | Model Context Protocol: how agents discover and call tools. The gateway publishes tool servers such as `learn` |
| **Layer** | One part of the deployment, deployed as one Azure deployment (`<workload>-<layer>`) |
| **Deployment name** | The landing zone's folder on your machine, `deployments/<name>/`, and the value of `-Config` (for example `contoso`). Can differ from the workload name |
| **Workload name** | The short name in every resource name (`ailz5`) |
| **Runtime principals** | The users, groups and identities allowed to call an environment's aliases |
| **What-if** | A preview of the changes a deployment would make |
| **Soft delete, purge** | Deleted Foundry accounts and Key Vaults are kept for a while (soft delete); purging removes them for good and frees the name |
| **Purge protection** | A Key Vault setting that forbids purging until the retention period ends. Off by default here |
| **Smoke test** | A quick test that the deployed landing zone works as promised |
| **Evidence** | The recorded requests and responses behind each test result |
| **Relay** | How agent scripts reach private resources from your machine: Run Command on the jumpbox |
