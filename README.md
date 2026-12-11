# Azure AI Landing Zone with AI Gateway

Bicep for a production-ready **Agent Landing Zone** with an **Azure AI Gateway** in front of every model and MCP tool.
You describe your environment in **one YAML file** (or answer a **wizard**), and the scripts take you through every
stage: prerequisites, configure, prepare and pre-check, deploy, test with a report, monitor, operate and delete.

> **Disclaimer:** this code is provided **as is**, without warranty of any kind. Deploy and test it in a **test environment** first, and review it against your organization's security, compliance and cost requirements, before using it in production. You're responsible for the resources it deploys and their costs.

Built from two Microsoft references:
[Agent Landing Zone](https://azure.github.io/AI-Landing-Zones/agent-landing-zone/deploy-infra-only/) (Foundry, Agent
Service, Zero Trust networking, rebuilt in plain Bicep) and the
[AI Gateway labs](https://azure.github.io/aigateway/labs/quickstart/) (identity, private routing, content safety,
token, request and cost limits, routing, failover, MCP governance, telemetry).

## Start here: the user guide

**[docs/USER-GUIDE.md](docs/USER-GUIDE.md)** is the complete end-to-end guide: the architecture, how a request flows,
the design choices, then every stage in order (deploy, test, monitor, agents, operate, delete), with diagrams and the
tests explained one by one. Also as a printable [PDF](docs/USER-GUIDE.pdf).

The guides per stage below remain the detailed reference for each step.

## Your choices

| Question | Options |
|---|---|
| Do you have a hub? | **existing** (yours) · **new** (we deploy VNet, Azure Firewall, Bastion, private DNS) · **none** |
| Where does the AI Gateway run? | **hub** (shared, in the hub VNet; default) · **dedicated** (shared, own VNet and subscription) · **perEnvironment** (one per spoke) |
| Which environments? | dev, test, prod, each in its own or a shared subscription |
| Spoke per environment? | **new** (one /21, subnets carved for you) · **existing** (your VNet; we add only the subnets you ask for) |
| Names, regions, models, limits, budgets, features | Per environment, in the same file |

Every environment gets **its own Foundry for models** (only the gateway can call it, unless you add its optional project) and **its own Foundry for
agents** (projects use models only through the gateway). Dev and prod never share a Foundry.

```mermaid
flowchart LR
  subgraph HUB["Hub VNet (connectivity)"]
    FW[Azure Firewall]
    GW["AI Gateway (shared)"]
  end
  subgraph DEV["Dev spoke"]
    DA[Foundry agents] --> GW
    DM[Foundry models]
  end
  subgraph PROD["Prod spoke"]
    PA[Foundry agents] --> GW
    PM[Foundry models]
  end
  GW -- chat-dev --> DM
  GW -- chat-prod --> PM
```

## Quick start

New to it? Start with the **[deployment workflow and decision tree](docs/deployment-workflow.md)**: every decision,
what must be in place before each step, and an interactive navigator that walks you from design to removal.

[![The deployment decision tree, from design to removal](docs/media/deployment-decision-tree.svg)](docs/deployment-workflow.md)

**1. Get the code and sign in:**

```powershell
git clone https://github.com/alexfadle_microsoft/azure-ai-landing-zone.git
cd azure-ai-landing-zone
az login --tenant <tenant-id>
```

**2. Create your environment values file**, then fill in your IDs and email:

```powershell
Copy-Item config/landing-zone.env.example config/landing-zone.env
```

Open the new file to edit it:

```powershell
code config/landing-zone.env        # or: notepad config/landing-zone.env
```

The copy has every key with an empty value. **Enter your values between the quotes and save the file.** The scripts
stop and name any required value that is still empty:

```ini
# Required
AILZ_TENANT_ID=""                    # az account show --query tenantId -o tsv
AILZ_HUB_SUBSCRIPTION_ID=""          # connectivity subscription (hub, and the AI Gateway with placement hub): az account list -o table
AILZ_CORP_SUBSCRIPTION_ID=""         # landing zone subscription for the environments: az account list -o table
AILZ_OPERATOR_OBJECT_ID=""           # your own object ID: az ad signed-in-user show --query id -o tsv
AILZ_ALERT_EMAIL=""                  # who receives alerts and budget notifications

# Optional
AILZ_JUMPBOX_PASSWORD=""             # leave empty: the deployment asks for it
AILZ_DEV_SUBSCRIPTION_ID=""          # only for examples in config/examples/ that use them
AILZ_PROD_SUBSCRIPTION_ID=""
AILZ_AI_PLATFORM_SUBSCRIPTION_ID=""
```

Example of a filled-in value: `AILZ_TENANT_ID="5e8a1c2d-3b4f-4a6e-9c0d-1f2e3a4b5c6d"`. Git ignores
`config/landing-zone.env`, so your IDs are never committed.

**3. Write the configuration** (wizard):

```powershell
./scripts/New-LandingZoneConfig.ps1
```

**4. Prepare Azure** (checks every prerequisite, offers to fix what's missing):

```powershell
./scripts/Initialize-Prerequisites.ps1 -Config config/landing-zone.yaml
```

**5. Pre-check:**

```powershell
./scripts/Test-LandingZoneConfig.ps1 -Config config/landing-zone.yaml
```

**6. Preview** (changes nothing):

```powershell
./scripts/Deploy-LandingZone.ps1 -Config config/landing-zone.yaml -WhatIf
```

**7. Deploy:**

```powershell
./scripts/Deploy-LandingZone.ps1 -Config config/landing-zone.yaml
```

**8. Smoke test and report:**

```powershell
./scripts/Invoke-SmokeTest.ps1 -Config config/landing-zone.yaml -Environment dev
```

## Guides, one per stage

| # | Guide | You learn |
|---|---|---|
| | [Deployment workflow](docs/deployment-workflow.md) | The decision tree for the whole deployment, the gate before each step, and the interactive navigator |
| | [Runbook](docs/runbook.md) | Every script and what it does, by stage, then the whole deployment step by step with each command and its expected output |
| 0 | [Architecture](docs/00-architecture.md) | A 34-slide animated presentation, building blocks, the three gateway placements, network layout, deployment layers, security |
| 1 | [Prerequisites](docs/01-prerequisites.md) | Subscriptions, roles, tools, getting the code, signing in, your environment values |
| 2 | [Configure](docs/02-configure.md) | The wizard, the YAML file section by section, ready-made examples |
| 3 | [Prepare Azure and pre-check](docs/03-precheck.md) | Resource providers and tools; what is validated before deploying; firewall rules for an existing hub |
| 4 | [Deploy](docs/04-deploy.md) | Layers, timing, deploying one layer at a time, re-runs |
| 5 | [Test and report](docs/05-test-and-report.md) | The 23 smoke tests, the evidence report (text, HTML, PDF), calling aliases, jumpbox and prompt agent tests |
| 6 | [Monitor](docs/06-monitor.md) | The Azure Monitor dashboard (Foundry, AI Gateway, firewall), workbooks, alerts and what to do when one fires, useful queries |
| 7 | [Operate](docs/07-operate.md) | Onboarding app teams, changing limits and models, adding environments |
| 8 | [Delete](docs/08-delete.md) | Removing one environment or everything, safely |
| 9 | [Demo](docs/09-demo.md) | A 40-minute customer demo with commands and expected results |
| 10 | [Agents](docs/10-agents.md) | Optional: deploy, test and remove a Foundry hosted agent, a Container App agent with web chat, and a prompt agent lab, all through the AI Gateway |
| | [Troubleshooting](docs/troubleshooting.md) | Every problem met in real deployments, and its fix |
| | [Demos](docs/videos.md) | Configure (three ways) and deploy, as terminal animations, with narration scripts |

## Repository layout

```
config/
  landing-zone.yaml            your configuration (the only file you edit)
  landing-zone.example.yaml    fully commented template
  landing-zone.schema.json     VS Code autocomplete and validation
  examples/                    existing hub, existing spoke, dedicated gateway, gateway per environment
infra/
  layers/                      monitoring, connectivity, ai-platform, environment, insights (one deployment each)
  core/ security/ governance/ routing/ tools/ observability/ integration/ network/ data/ modules/
scripts/
  New-LandingZoneConfig.ps1    wizard
  Initialize-Prerequisites.ps1 Test-LandingZoneConfig.ps1  Deploy-LandingZone.ps1
  Invoke-PostDeployment.ps1    Invoke-SmokeTest.ps1  New-SmokeTestReport.ps1  Remove-LandingZone.ps1
  lib/                         configuration loader and layer helpers
  optional/                    Azure DevOps pipeline setup
tests/
  smoke/                       Pester smoke tests (with evidence capture)
  private/                     jumpbox tests: private network, prompt agent
pipelines/                     optional Azure Pipelines definitions
docs/                          one guide per stage
```

## Known limits

- The AI Gateway (`Microsoft.ApiManagement/aigateways@2026-11-01`) is newer than Bicep's type catalog; templates
  suppress warning BCP081. What-if may fail for it; the deploy script then runs preflight validation instead.
- The AI Gateway has one workspace, so a shared gateway separates environments with aliases (`chat-dev`, `chat-prod`)
  and alias-scoped roles.
- The gateway's inbound private endpoint needs Microsoft's approval (`AllowPrivateEndpoints`); until then its runtime
  endpoint is public and protected by Microsoft Entra ID and roles. Its calls to Foundry are private.
- The gateway saves content safety policies but doesn't enforce them yet; the Foundry content filter on every model
  deployment does the blocking.
- The Foundry project connection to the gateway (lab 32) is an Emerging feature.
