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

> **Already deployed with `config/landing-zone.yaml`?** Each landing zone now has its own folder in `deployments/`,
> which Git never touches. Move your file there **before** you pull this version: see
> [Move an existing configuration](docs/02-configure.md#move-an-existing-configuration).

The same ten steps as the [runbook](docs/runbook.md#part-2-step-by-step-deployment), in the same order: each one
links to its detailed version, with the full expected output. Run them in **PowerShell 7**, from the repository
folder, and don't start a step until the one before **ends as shown**.

**1. Get the code from GitHub** ([details](docs/runbook.md#step-1-get-the-code-from-github))

```powershell
git clone https://github.com/amummarshh/azure-ai-landing-zone.git
cd azure-ai-landing-zone
```

**2. Sign in to Azure** ([details](docs/runbook.md#step-2-sign-in-to-azure))

```powershell
az login --tenant <tenant-id>
```

**3. Create your deployment** ([details](docs/runbook.md#step-3-create-your-deployment)). Each landing zone gets its own
folder, `deployments/<name>/`, which is never overwritten and which Git ignores
([why](docs/02-configure.md#one-folder-per-deployment)). Here it's called `contoso`: use your own name. It only names
the folder; Azure resource names come from the **workload name** you set in the file
([two names](docs/02-configure.md#2-configure)).

Choose **one** of the two ways:

**Option A, the wizard:** it asks the questions and writes your answers, IDs included, into
`deployments/<name>/landing-zone.yaml`. Then skip step 4.

**Command** (`<name>` is your deployment's name):

```powershell
./scripts/New-LandingZoneConfig.ps1 -Name <name>
```

Example, for the deployment `contoso`:

```powershell
./scripts/New-LandingZoneConfig.ps1 -Name contoso
```

Ends with `Configuration written to ...\deployments\contoso\landing-zone.yaml`.

**Option B, a template:** you edit a file yourself.

1. Pick the template closest to your scenario:

   | Template name (`-FromTemplate`) | File it copies | Use it when |
   |---|---|---|
   | `full` | `config/landing-zone.example.yaml` | You want every setting, each with a comment |
   | `existing-hub` | `config/examples/existing-hub.yaml` | You already have a hub |
   | `existing-spoke` | `config/examples/existing-spoke.yaml` | You have a hub and an existing VNet for the environment |
   | `dedicated-gateway` | `config/examples/dedicated-gateway.yaml` | New hub; the AI Gateway in its own VNet and subscription |
   | `per-environment-gateway` | `config/examples/per-environment-gateway.yaml` | New hub; one AI Gateway per environment |

2. Create your deployment folder from it. The command copies the template into `deployments/<name>/` as
   `landing-zone.yaml`, your own copy, plus an empty `landing-zone.env` for your IDs. The template itself stays
   unchanged.

   **Command** (`<name>` is your deployment's name, `<template>` a template name from the table):

   ```powershell
   ./scripts/New-LandingZoneConfig.ps1 -Name <name> -FromTemplate <template>
   ```

   Example, for the deployment `contoso`, from the `full` template:

   ```powershell
   ./scripts/New-LandingZoneConfig.ps1 -Name contoso -FromTemplate full
   ```

   Ends with `Created deployments/contoso/ with your own copies of the full template`.

3. Edit your copy and replace the values with yours ([section by section](docs/02-configure.md#section-by-section)).

   **Command:**

   ```powershell
   code deployments/<name>/landing-zone.yaml
   ```

   Example, for the deployment `contoso`:

   ```powershell
   code deployments/contoso/landing-zone.yaml
   ```

4. Then do step 4.

**4. Fill in your environment values (template only)** ([details](docs/runbook.md#step-4-fill-in-your-environment-values-template-only)).
Only for option B: skip this step if you used the wizard.

**Command** (`<name>` is your deployment's name):

```powershell
code deployments/<name>/landing-zone.env        # or: notepad deployments/<name>/landing-zone.env
```

Example, for the deployment `contoso`:

```powershell
code deployments/contoso/landing-zone.env        # or: notepad deployments/contoso/landing-zone.env
```

Enter your values between the quotes and save. The pre-check (step 6) names any required value that is still empty:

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

**5. Prepare Azure** ([details](docs/runbook.md#step-5-prepare-azure)): checks every prerequisite and offers to fix what's
missing.

**Command** (`<name>` is your deployment's name):

```powershell
./scripts/Initialize-Prerequisites.ps1 -Config <name>
```

Example, for the deployment `contoso`:

```powershell
./scripts/Initialize-Prerequisites.ps1 -Config contoso
```

Must end with `All N prerequisites are met.`

**6. Pre-check** ([details](docs/runbook.md#step-6-pre-check)): validates the file and Azure, and tests AI Search capacity.
Changes nothing, apart from a temporary AI Search test service it deletes again.

**Command** (`<name>` is your deployment's name):

```powershell
./scripts/Test-LandingZoneConfig.ps1 -Config <name>
```

Example, for the deployment `contoso`:

```powershell
./scripts/Test-LandingZoneConfig.ps1 -Config contoso
```

Must end with `Pre-check PASSED`. If you skip this step, the deploy (step 8) runs it for you
([checks the deploy runs first](docs/04-deploy.md#checks-the-deploy-runs-first)). When something has no capacity (for example AI Search in a busy region), it offers
an alternative and asks `Use it? ... [y] yes / [n] no`: answer `y` to save it in your file. Fix any `XX` line and run
it again.

**7. Preview (what-if)** ([details](docs/runbook.md#step-7-preview-what-if)): changes nothing.

**Command** (`<name>` is your deployment's name):

```powershell
./scripts/Deploy-LandingZone.ps1 -Config <name> -WhatIf
```

Example, for the deployment `contoso`:

```powershell
./scripts/Deploy-LandingZone.ps1 -Config contoso -WhatIf
```

Must end with `What-if complete. Nothing was changed.`

**8. Deploy** ([details](docs/runbook.md#step-8-deploy)): about 1 hour 30 for a hub and two environments. Keep the computer
awake.

**Command** (`<name>` is your deployment's name):

```powershell
./scripts/Deploy-LandingZone.ps1 -Config <name>
```

Example, for the deployment `contoso`:

```powershell
./scripts/Deploy-LandingZone.ps1 -Config contoso
```

Must end with `Deployment complete.` Then **back up `deployments/contoso/`** (a team share, or a private repository):
you need it to update or delete this landing zone ([how](docs/02-configure.md#back-up-your-deployment-folder)). If a
layer fails, the script says what to change: fix it, and run steps 6 and 8 again.

**9. Check the deployment** ([details](docs/runbook.md#step-9-check-the-deployment)): every layer `Succeeded`.

```powershell
az deployment sub list --subscription <landing-zone-subscription-id> --query "[?starts_with(name, 'ailz-')].{name:name, state:properties.provisioningState}" -o table
```

Replace `ailz-` with your workload name followed by `-`.

**10. Smoke tests and report** ([details](docs/runbook.md#step-10-smoke-tests-and-report)): once per environment.

**Command** (`<name>` is your deployment's name):

```powershell
./scripts/Invoke-SmokeTest.ps1 -Config <name> -Environment dev
```

Example, for the deployment `contoso`:

```powershell
./scripts/Invoke-SmokeTest.ps1 -Config contoso -Environment dev
```

Must show `Failed: 0`, and writes the evidence report.

The runbook continues with the tests from the jumpbox, agents, monitoring, day 2 operations and deletion
([steps 11 to 16](docs/runbook.md#part-2-step-by-step-deployment)).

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
deployments/                   one folder per landing zone, git-ignored (never overwritten, never committed)
  <name>/landing-zone.yaml     its configuration (the file you edit)
  <name>/landing-zone.env      its IDs and emails
  <name>/.generated/           its layer parameters, written by each deploy
config/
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
