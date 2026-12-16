# Runbook: every script, what it does, and the step-by-step deployment

This page has two parts:

1. **[Catalog](#part-1-catalog)**: every script and file in the repository you run or edit, by stage, with the features
   it provides and what it produces.
2. **[Step by step](#part-2-step-by-step-deployment)**: the full deployment, from `git clone` to delete, with each
   command and the output you should see.

The expected outputs come from real runs against this landing zone (hub `new`, shared gateway in the hub, `dev` and
`prod` in `eastus2`). **IDs, user names and the 5-character name suffixes (`-7kq2d`) are examples**: yours differ.
Every script prints its progress the same way:

| Marker | Meaning |
|---|---|
| `==>` | A new step or section |
| `OK` | That check or action succeeded |
| `..` | Waiting (registering, deleting, deploying) |
| `!!` | Warning: review it; it doesn't stop the run |
| `XX` | Error (pre-check): fix it before you continue |

---

## Part 1: Catalog

### Scripts by stage

`<name>` is your deployment's name, for example `contoso`.

| Stage | Script or file | Features it provides | When to run | Where it runs | Produces |
|---|---|---|---|---|---|
| **0. Get the code** | GitHub repository, `git clone` | The templates, scripts, configuration templates and docs | Once per machine; `git pull` for updates | Your machine (and the jumpbox for the private tests) | The `azure-ai-landing-zone` folder |
| **1. Prerequisites** | `config/landing-zone.env.example` → `deployments/<name>/landing-zone.env` | Holds the tenant ID, subscription IDs, your object ID, alert email and (optional) jumpbox password outside Git. Every script loads it automatically | Once, before configuring | Your machine | `deployments/<name>/landing-zone.env` (ignored by Git) |
| **2. Configure** | `scripts/New-LandingZoneConfig.ps1 -Name <name>` (wizard) | Creates the deployment folder `deployments/<name>/` (never overwrites one), asks about hub, AI Gateway placement, monitoring and each environment, and writes the configuration | Once per landing zone | Your machine | `deployments/<name>/landing-zone.yaml` |
| | `New-LandingZoneConfig.ps1 -Name <name> -FromTemplate full` (`config/landing-zone.example.yaml`) | Full template: every setting, commented, plus an env file for your IDs | Instead of the wizard | Your machine | `deployments/<name>/landing-zone.yaml` and `landing-zone.env` |
| | `-FromTemplate existing-hub`, `existing-spoke`, `dedicated-gateway`, `per-environment-gateway` (`config/examples/*.yaml`) | Short starting points | Instead of the wizard, closest scenario | Your machine | `deployments/<name>/landing-zone.yaml` and `landing-zone.env` |
| | `config/landing-zone.schema.json` | Autocomplete and validation of the YAML in VS Code | While editing | VS Code | — |
| | `deployments/<name>/` | One folder per landing zone: its configuration, env file and `.generated/` parameters. Git-ignored, never overwritten; every script takes `-Config <name>`. Back it up ([why](02-configure.md#one-folder-per-deployment)) | Kept for the landing zone's lifetime | Your machine (and your backup) | — |
| **3. Prepare Azure** | `scripts/Initialize-Prerequisites.ps1` | Checks every prerequisite item by item (PowerShell 7, Azure CLI 2.75+, Bicep, the `aigateway` CLI extension, PowerShell modules, configuration values, sign-in tenant, 18 resource providers in every subscription in the configuration, and with a new hub the `Microsoft.Network/AllowBringYourOwnPublicIpAddress` feature in the connectivity subscription) and offers to fix each missing one ([y]/[n]); ends with a report of every item | Once per new subscription; safe to repeat | Your machine | Nothing in Azure except provider and feature registrations |
| **4. Pre-check** | `scripts/Test-LandingZoneConfig.ps1` | Validates the file (required values, modes, names, lengths, address overlap) and Azure (your roles, existing hub/spoke/DNS zones, AI Gateway region, model quota, jumpbox VM size). Changes nothing. `-SkipAzureChecks` checks only the file | Before every deployment and after every configuration change | Your machine | `Pre-check PASSED` or a list of `XX` errors |
| **5. Preview** | `scripts/Deploy-LandingZone.ps1 -WhatIf` | What-if of every layer: what would be created or updated. Changes nothing | Before every deployment | Your machine | A list of resources per layer |
| **6. Deploy** | `scripts/Deploy-LandingZone.ps1` | Deploys the layers in order (monitoring, connectivity, platform, environments, insights), then post-deployment. `-Environment` and `-Layer` limit the run. Retries a failed layer once | First deployment and every change | Your machine | The landing zone; `deployments/<name>/.generated/<layer>.parameters.json` |
| | `scripts/Invoke-PostDeployment.ps1` (run by the deploy script) | Applies the gateway baseline policies (token, request-rate and cost limits, content safety) and the OpenTelemetry export to Application Insights | Automatically; or `-Layer postdeploy` | Your machine | Gateway policies and telemetry |
| | `infra/layers/*.bicep` | The Bicep templates of each layer (see [Layers](#bicep-layers)) | Deployed by the script | Azure | — |
| **7. Test** | `scripts/Invoke-SmokeTest.ps1` | Runs 23 Pester tests against one environment: resources, private and keyless Foundry, private endpoints, gateway policies, telemetry, 401/200/400, environment isolation (403), token limit (429), cost limit (403), failover, MCP tools, and with `chat-auto` automatic model selection (which model answered); `-ChatAlias` picks the alias the chat tests use | After every deployment or change | Your machine (public gateway endpoint, your Entra token) | Console result; `test-results/smoke-report-<time>.md/.html/.pdf`, `smoke-<env>.xml` |
| | `scripts/New-SmokeTestReport.ps1` (run by the smoke test) | Builds the evidence report: every command and HTTP request (tokens redacted), status and raw response | Automatically | Your machine | The report files |
| | `tests/smoke/LandingZone.Tests.ps1` | The test definitions | Run by the smoke test | — | — |
| | `tests/private/Test-PrivateNetwork.ps1` | From inside the network: every PaaS name resolves to a private IP in the spoke; Foundry refuses calls that bypass the gateway; egress goes through the firewall | After the first deployment, for acceptance | **Jumpbox** (Bastion) | Console result |
| | `tests/private/Test-PromptAgent.ps1` | A model call through the Foundry project's gateway connection, then a prompt agent created, asked a question and deleted | After the first deployment, for acceptance | **Jumpbox** | Console result |
| **8. Monitor** | `Deploy-LandingZone.ps1 -Layer insights` (`infra/observability/*.bicep`) | Dashboard *AI Landing Zone - Monitoring*, 3 workbooks (AI Gateway, Foundry models, Network and firewall), 8 alerts, budgets per environment | Deployed with everything; again after adding an environment or changing a tile | Azure portal | Dashboard, workbooks, alerts |
| **9. Day 2 operations** | `Deploy-LandingZone.ps1 -Environment <env> -Layer <layers>` | The same deploy script, limited to what changed: access, limits, budgets, model capacity, models, MCP servers, environments, IP filter | For every change: edit → pre-check → `-WhatIf` → deploy → smoke test | Your machine | Updated resources |
| | `scripts/common.ps1` → `Get-DeploymentOutputs` | Reads an environment's endpoints and names (gateway URL, aliases, Foundry accounts, project endpoint) for app teams and demos | Any time | Your machine | A table of outputs |
| **10. Demo** | `docs/09-demo.md` (commands, no script) | Guided walk-through of architecture, network isolation, identity (401/200), governance (429/403/400), failover, agents, MCP, observability, then the smoke tests as proof | Acceptance with a customer, demos | Your machine + jumpbox + portals | — |
| **Optional: agents** | `scripts/agents/Deploy-HostedAgent.ps1`, `Test-HostedAgent.ps1`, `Remove-HostedAgent.ps1` | Foundry hosted agent (Microsoft Agent Framework, `agents/hosted-agent`): builds the image into the private registry (opened to the Azure build service for the build only, after you confirm), creates the agent, gives its identity gateway access, and deploys **its own web chat** (`ailz-hosted-agent-chat`; `-NoChat` skips it); tests the agent and a message through its chat; removes both | When you want to try hosted agents ([guide](10-agents.md)) | Your machine (relayed through the jumpbox) | Hosted agent; `Documents\ailz-agent-results\` |
| | `scripts/agents/Deploy-ContainerAppAgent.ps1`, `Test-ContainerAppAgent.ps1`, `Remove-ContainerAppAgent.ps1` | Container App agent with web chat (Microsoft Agent Framework, `agents/container-app-agent`) on the internal Container Apps environment, with its own agent, calling the gateway and Microsoft Learn with the workload identity; tests (standard prompts, Learn grounding, a two-turn conversation); removes it | When you want a self-hosted agent with a UI | Your machine (private calls relayed through the jumpbox) | Container app; `Documents\ailz-agent-results\` |
| | `scripts/agents/Start-PromptAgentLab.ps1` | Prompt agent on the gateway model with a menu: quick test, content safety, conversation, chat, traffic burst; saves results, deletes its agent (`-KeepAgent` keeps it for the Foundry portal, `-RemoveAgent <name>` deletes a kept one later, `-Run 6` runs everything without the menu) | Any time, for testing or demos | Your machine (relayed through the jumpbox) | `Documents\ailz-agent-results\` |
| **11. Delete** | `scripts/Remove-LandingZone.ps1` | Removes environments (`-Environment`) or everything (`-All`) in a safe order, purges Foundry accounts and Key Vaults, removes peerings, DNS links, aliases and subnets the landing zone added. Never deletes anything marked `existing`. `-WhatIf` previews | End of a test, or decommission | Your machine | Deleted resources |
| **Optional: CI/CD** | `scripts/optional/Initialize-AzureDevOps.ps1 -Config <name>` | Azure DevOps project, service connection `sc-ailz` (workload identity federation), environments with approvals, variable group `ailz-<name>` from the deployment's `landing-zone.env`, pipelines; optional Managed DevOps Pool | Once, and again for each new deployment or `.env` change | Your machine | Azure DevOps setup |
| | `pipelines/azure-pipelines.yml` (`ailz-deploy`) + `pipelines/templates/*.yml` | Run form → validate → prerequisites → pre-check → preview → approval → shared layers → each environment (approval except dev): deploy, smoke tests, optional agents | Manual run | Azure DevOps | What-if, smoke reports, agent results, JUnit |
| | `pipelines/teardown.yml` (`ailz-teardown`) | Deletes one environment or everything, after the typed workload name and an approval | Manual run | Azure DevOps | — |
| | `pipelines/pull-request.yml` (`ailz-pull-request`) | Bicep build and PowerShell syntax of every pull request | Pull request to `main` | Azure DevOps | Check result |
| | `bootstrap/devops-pool.bicep` | Optional Managed DevOps Pool in your network | Deployed by `Initialize-AzureDevOps.ps1 -PoolSubnetId` | Azure | Agent pool |
| *Internal* | `scripts/lib/Config.ps1`, `scripts/lib/Layers.ps1`, `scripts/common.ps1` | Configuration loading and naming, layer parameters, shared helpers | Used by the scripts; not run directly | — | — |
| *Internal* | `tools/recordings/*`, `tools/diagrams/*` | Generate the documentation animations and diagrams | Only to update the docs | — | `docs/media/*` |

### Bicep layers

| # | Layer | Template | Runs when | Deployment name | Creates | Typical time |
|---|---|---|---|---|---|---|
| 1 | Monitoring | `infra/layers/monitoring.bicep` | Always | `<workload>-monitoring` | `rg-<workload>-monitor-<region>`: Log Analytics, gateway Application Insights, action group | 2 min |
| 2 | Connectivity | `infra/layers/connectivity.bicep` | `hub.mode: new` | `<workload>-connectivity` | `rg-hub-<region>`: hub VNet, Azure Firewall and policy, Bastion, 9 private DNS zones, gateway subnet | 10–15 min |
| 3 | AI platform | `infra/layers/ai-platform.bicep` | Placement `hub` or `dedicated` | `<workload>-platform` | `rg-<workload>-aigw-<region>`: AI Gateway, backend identity, MCP servers | 3–5 min |
| 4 | Environment | `infra/layers/environment.bicep` | Once per enabled environment | `<workload>-env-<env>` | `-network` / `-ai` / `-ops` groups: spoke, Foundry models and agents accounts, Cosmos DB, AI Search, Storage, Key Vault, private endpoints, jumpbox, budget; the environment's model provider, aliases and roles on the gateway | 25–40 min each |
| 5 | Insights | `infra/layers/insights.bicep` | Always | `<workload>-insights` | Dashboard, workbooks, alerts | 2 min |
| 6 | Post-deployment | `scripts/Invoke-PostDeployment.ps1` | Each gateway | — | Gateway baseline policies, OpenTelemetry export | 3–10 min |

---

## Part 2: Step-by-step deployment

| Step | What | Command | Time |
|---|---|---|---|
| 1 | Get the code from GitHub | `git clone` | 1 min |
| 2 | Sign in to Azure | `az login` | 1 min |
| 3 | Create your deployment (its own folder) | `New-LandingZoneConfig.ps1 -Name <name>` (wizard or `-FromTemplate`) | 10–20 min |
| 4 | Fill in your values (template only) | `deployments/<name>/landing-zone.env` | 5 min |
| 5 | Prepare Azure | `Initialize-Prerequisites.ps1` | 2–10 min |
| 6 | Pre-check | `Test-LandingZoneConfig.ps1` | 1–2 min |
| 7 | Preview | `Deploy-LandingZone.ps1 -WhatIf` | 3–5 min |
| 8 | Deploy | `Deploy-LandingZone.ps1` | about 1 hour 30 for a hub and two environments |
| 9 | Check the deployment | `az deployment sub list` | 1 min |
| 10 | Smoke tests and report | `Invoke-SmokeTest.ps1` | 3 min per environment |
| 11 | Tests from the jumpbox | `Test-PrivateNetwork.ps1`, `Test-PromptAgent.ps1` | 10 min |
| 11b | Agents (optional) | `scripts/agents/*`: prompt agent lab, Container App agent, Foundry hosted agent | 5–30 min |
| 12 | Monitor | Dashboard, workbooks, alerts | 5 min |
| 13 | After the first deployment | Jumpbox password, app team access | 10 min |
| 14 | Day 2 operations | Edit → pre-check → preview → deploy → test | per change |
| 15 | Demo | `docs/09-demo.md` | 30–40 min |
| 16 | Delete | `Remove-LandingZone.ps1 -Config <name>`, with that landing zone's own folder | 20–45 min |

Run every command in **PowerShell 7** (`pwsh`), from the repository folder.

### Step 1: get the code from GitHub

**Before:** PowerShell 7.4+, Azure CLI 2.70+, Git. Install with `winget install Microsoft.PowerShell`,
`winget install Microsoft.AzureCLI`, `winget install Git.Git`. The repository is private: you need read access, and
Git asks you to sign in to GitHub on the first clone (or run `gh auth login` first if you use the GitHub CLI).

```powershell
git clone https://github.com/<owner>/azure-ai-landing-zone.git
cd azure-ai-landing-zone
git log --oneline -1
```

Expected output:

```text
Cloning into 'azure-ai-landing-zone'...
remote: Enumerating objects: ...
Receiving objects: 100% (...), done.
Resolving deltas: 100% (...), done.

<commit> <latest commit message>
```

The last line is the latest commit on `main`. To update an existing copy later:

```powershell
git pull
```

```text
Already up to date.
```

(or the list of files that changed).

### Step 2: sign in to Azure

```powershell
az login --tenant <tenant-id>
az account show --query "{user:user.name, tenant:tenantId}" -o table
```

Expected output:

```text
User                    Tenant
----------------------  ------------------------------------
engineer@contoso.com    5e8a1c2d-3b4f-4a6e-9c0d-1f2e3a4b5c6d
```

**Before you continue:** in every subscription you will use you have **Owner**, or **Contributor + Role Based Access
Control Administrator** (the pre-check verifies it).

### Step 3: create your deployment

Each landing zone gets its own folder, `deployments/<name>/`, holding its configuration and its IDs. Here it is
called `contoso`; use your own name (lowercase letters, digits, hyphens). An existing folder is never overwritten,
and Git ignores the folder ([why](02-configure.md#one-folder-per-deployment)).

**Option A, the wizard:**

**Command** (`<name>` is your deployment's name):

```powershell
./scripts/New-LandingZoneConfig.ps1 -Name <name>
```

Example, for the deployment `contoso`:

```powershell
./scripts/New-LandingZoneConfig.ps1 -Name contoso
```

It asks, in order: tenant, workload name and deployment name; **hub** (`new` / `existing` / `none`); **AI Gateway
placement** (`hub` / `dedicated` / `perEnvironment`); monitoring; then for **dev, test and prod**: subscription,
region, spoke (`new` or `existing`), models, limits, budget, access and features. Press Enter to accept a
`[default]`. Your answers, IDs included, go into the file, so you can skip step 4. It ends with:

```text
    OK  Configuration written to C:\...\azure-ai-landing-zone\deployments\contoso\landing-zone.yaml
Next: ./scripts/Initialize-Prerequisites.ps1 -Config contoso
```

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

   Expected output:

   ```text
       OK  Created deployments/contoso/ with your own copies of the full template:
       deployments/contoso/landing-zone.yaml   copied from config/landing-zone.example.yaml (the template itself is unchanged)
       deployments/contoso/landing-zone.env    copied from config/landing-zone.env.example
   Next:
       1. Edit your configuration (every setting is explained in config/landing-zone.example.yaml):  code deployments/contoso/landing-zone.yaml
       2. Fill in your IDs and emails between the quotes:  code deployments/contoso/landing-zone.env
       3. Prepare Azure:  ./scripts/Initialize-Prerequisites.ps1 -Config contoso
   ```

3. Edit your copy and replace the values with yours (see [Configure](02-configure.md#section-by-section), section by
   section).

   **Command:**

   ```powershell
   code deployments/<name>/landing-zone.yaml
   ```

   Example, for the deployment `contoso`:

   ```powershell
   code deployments/contoso/landing-zone.yaml
   ```

4. Then do step 4.

**Back up the folder** once it's written, and after every change ([how](02-configure.md#back-up-your-deployment-folder)).

### Step 4: fill in your environment values (template only)

**Command** (`<name>` is your deployment's name):

```powershell
code deployments/<name>/landing-zone.env        # or: notepad deployments/<name>/landing-zone.env
```

Example, for the deployment `contoso`:

```powershell
code deployments/contoso/landing-zone.env        # or: notepad deployments/contoso/landing-zone.env
```

Fill in these values between the quotes (`KEY="value"`). Find them with the commands on the right:

| Value | What | How to find it |
|---|---|---|
| `AILZ_TENANT_ID` | Microsoft Entra tenant ID | `az account show --query tenantId -o tsv` |
| `AILZ_HUB_SUBSCRIPTION_ID` | Connectivity subscription (hub, and the AI Gateway with placement `hub`) | `az account list -o table` |
| `AILZ_CORP_SUBSCRIPTION_ID` | Landing zone subscription for the environments | `az account list -o table` |
| `AILZ_OPERATOR_OBJECT_ID` | Your object ID: you get access to the models and Foundry projects | `az ad signed-in-user show --query id -o tsv` |
| `AILZ_ALERT_EMAIL` | Who receives alerts and budget notifications (budgets are created only when set) | — |
| `AILZ_JUMPBOX_PASSWORD` | Optional. Empty: you're asked at deployment | — |

Expected output of the lookup commands, for example:

```text
PS> az account show --query tenantId -o tsv
5e8a1c2d-3b4f-4a6e-9c0d-1f2e3a4b5c6d

PS> az ad signed-in-user show --query id -o tsv
3c5e7a90-2b4d-4f6a-9e8c-1b3d5f7a9c1e
```

Git ignores the whole deployment folder; check it with:

**Command** (`<name>` is your deployment's name):

```powershell
git check-ignore deployments/<name>/landing-zone.env
```

Example, for the deployment `contoso`:

```powershell
git check-ignore deployments/contoso/landing-zone.env
```

```text
deployments/contoso/landing-zone.env
```

### Step 5: prepare Azure

**Command** (`<name>` is your deployment's name):

```powershell
./scripts/Initialize-Prerequisites.ps1 -Config <name>
```

Example, for the deployment `contoso`:

```powershell
./scripts/Initialize-Prerequisites.ps1 -Config contoso
```

Expected output (first run on a new machine; the aigateway extension and two providers missing, both accepted):

```text
==> Tools
    OK  PowerShell 7: PowerShell 7.6.10
    OK  Azure CLI: Azure CLI 2.94.0
    OK  Bicep: Bicep CLI version 0.49.2 (b34271ac51)
    ..  Azure CLI extension: aigateway is not installed (the scripts use it for the AI Gateway; it's a preview extension, installed with Microsoft's installer https://aka.ms/aigateway-cli-install-ps)
        Download and run the installer for you? [y] yes / [n] no: y
Installed 'aigateway' 1.0.0b34 successfully.
    OK  Azure CLI extension: aigateway 1.0.0b34
    OK  On-demand CLI extensions: installed when a command needs them
    OK  PowerShell module: powershell-yaml 0.4.11
    OK  PowerShell module: Pester 6.2.0

==> Configuration deployments/contoso/landing-zone.yaml
    OK  Configuration: loaded; 2 environment(s): dev, prod

==> Sign-in
    OK  Azure sign-in: signed in as engineer@contoso.com to tenant 5e8a1c2d-3b4f-4a6e-9c0d-1f2e3a4b5c6d

==> Resource providers
    ..  Providers in Contoso-Connectivity: 2 of 18 not registered: Microsoft.DevTestLab, Microsoft.Portal
        Register them for you? (once per subscription; it changes nothing else) [y] yes / [n] no: y
        registering: Microsoft.DevTestLab, Microsoft.Portal
    OK  Providers in Contoso-Connectivity: registered 2: Microsoft.DevTestLab, Microsoft.Portal
    OK  Providers in Contoso-Corp: all 18 registered
    OK  Public IP feature in Contoso-Connectivity: Microsoft.Network/AllowBringYourOwnPublicIpAddress registered

==> Report

Item                             Status Detail
----                             ------ ------
PowerShell 7                     Ready  PowerShell 7.6.10
Azure CLI                        Ready  Azure CLI 2.94.0
Bicep                            Ready  Bicep CLI version 0.49.2 (b34271ac51)
Azure CLI extension              Fixed  aigateway 1.0.0b34
On-demand CLI extensions         Ready  installed when a command needs them
PowerShell module                Ready  powershell-yaml 0.4.11
PowerShell module                Ready  Pester 6.2.0
Configuration                    Ready  loaded; 2 environment(s): dev, prod
Azure sign-in                    Ready  signed in as engineer@contoso.com to tenant 5e8a1c2d-3b4f-4a6e-9c0d-1f2e3a4b5c6d
Providers in Contoso-Connectivity Fixed registered 2: Microsoft.DevTestLab, Microsoft.Portal
Providers in Contoso-Corp        Ready  all 18 registered
Public IP feature in Contoso-Connectivity Ready Microsoft.Network/AllowBringYourOwnPublicIpAddress registered

All 12 prerequisites are met (2 fixed now). Next: ./scripts/Test-LandingZoneConfig.ps1 -Config contoso
```

Answer `n` and the item shows **Declined** with the command to do it yourself; the script then ends with
`N of M prerequisites still need your action:` and the list. **Must end with** `All N prerequisites are met.`

### Step 6: pre-check

**Quick check of the file only** (offline, seconds):

**Command** (`<name>` is your deployment's name):

```powershell
./scripts/Test-LandingZoneConfig.ps1 -Config <name> -SkipAzureChecks
```

Example, for the deployment `contoso`:

```powershell
./scripts/Test-LandingZoneConfig.ps1 -Config contoso -SkipAzureChecks
```

```text
==> Configuration: deployments/contoso/landing-zone.yaml
    OK  Values loaded from deployments/contoso/landing-zone.env
    OK  Hub: new
    OK  AI Gateway: hub (aigw-ailz-eus2 in rg-ailz-aigw-eus2)
    OK  Monitoring: rg-ailz-monitor-eus2 in eastus2
    OK  Environment dev: new spoke 10.10.0.0/21, eastus2, models aif-ailz-dev-eus2-models-7kq2d
    OK  Environment prod: new spoke 10.11.0.0/21, eastus2, models aif-ailz-prod-eus2-models-m4xpe

==> Address plan
    OK  No overlap across 3 ranges: hub 10.0.0.0/22; dev spoke 10.10.0.0/21; prod spoke 10.11.0.0/21

Configuration checks passed (Azure checks skipped).
```

**Full check** (adds access, region, quota, VM capacity):

**Command** (`<name>` is your deployment's name):

```powershell
./scripts/Test-LandingZoneConfig.ps1 -Config <name>
```

Example, for the deployment `contoso`:

```powershell
./scripts/Test-LandingZoneConfig.ps1 -Config contoso
```

```text
==> Configuration: deployments/contoso/landing-zone.yaml
    ... (as above)

==> Address plan
    OK  No overlap across 3 ranges: hub 10.0.0.0/22; dev spoke 10.10.0.0/21; prod spoke 10.11.0.0/21

==> Access
    OK  Subscription 7f3b2a10-1c2d-4e5f-8a9b-0c1d2e3f4a5b : User Access Administrator, Owner
    OK  Subscription 4a6c8e00-2b3d-4f5a-9c1e-3d5f7a9b1c3e : User Access Administrator, Owner

==> Regions, capacity and quota
    OK  AI Gateway is offered in eastus2
    OK  dev: OpenAI.GlobalStandard.text-embedding-3-large needs 100 (all environments in this subscription and region), 1800 free
    OK  dev: OpenAI.DataZoneStandard.gpt-5-mini needs 100 (all environments in this subscription and region), 570 free
    OK  dev: OpenAI.GlobalStandard.gpt-5-mini needs 100 (all environments in this subscription and region), 1899 free
    OK  dev: jumpbox size Standard_D2s_v6 is available
    OK  prod: OpenAI.GlobalStandard.text-embedding-3-large needs 100 (all environments in this subscription and region), 1800 free
    OK  prod: OpenAI.DataZoneStandard.gpt-5-mini needs 100 (all environments in this subscription and region), 570 free
    OK  prod: OpenAI.GlobalStandard.gpt-5-mini needs 100 (all environments in this subscription and region), 1899 free

==> Deployable resources: regions, subscription access, zones, names, quota
    OK  Hub rg-hub-eus2: firewall and Bastion offered in eastus2, zones available, 995 public IPs free
    OK  Environment dev: Foundry, Storage, Key Vault and Agent Service are offered in eastus2; names are free or already this landing zone's
    OK  Environment dev (Cosmos DB) in eastus2: new Cosmos DB accounts are allowed for this subscription
    ..  Testing AI Search (basic) capacity in eastus: creating a temporary service srchtestailzk3m9qa, deleted right after (about 3 min)
    OK  Environment dev (AI Search) in eastus: has capacity (Azure accepted a test service; deleted again)
    OK  Environment prod: Foundry, Storage, Key Vault and Agent Service are offered in eastus2; names are free or already this landing zone's
    OK  Environment prod (Cosmos DB) in eastus2: new Cosmos DB accounts are allowed for this subscription
    OK  Environment prod (AI Search) in eastus: has capacity (tested 12/05/2026 10:14:02; kept for 12 hours)

Pre-check PASSED. Next: ./scripts/Deploy-LandingZone.ps1 -Config contoso -WhatIf
```

When AI Search, Cosmos DB, the jumpbox size or model quota has no capacity, the pre-check offers alternatives and asks
you to confirm (`y` saves it to the configuration file, `n` tries the next one). See
[When something has no capacity](03-precheck.md#when-something-has-no-capacity).

**Must end with** `Pre-check PASSED`. A failure looks like this; fix the file and run again:

```text
    XX  dev: VM size Standard_D2as_v6 is restricted in eastus2 (NotAvailableForSubscription). Pick another jumpbox.vmSize or region.

Pre-check FAILED: 1 error(s) to fix before deploying.
```

`<name>` is your deployment's name, for example `contoso`.

| Common error | Fix |
|---|---|
| `These variables are used by the configuration but not set: ...` | Fill them in `deployments/<name>/landing-zone.env` |
| `Address overlap: ...` | Change one `addressSpace` |
| `... no alternative was accepted (...). Don't deploy yet: ...` | Nothing with capacity was confirmed: follow the advice printed (request quota or capacity), or add regions to `data.alternativeRegions`, then run again |
| `... works (...): set ... in <file>, or run the pre-check in a terminal to confirm it` | Non-interactive run (pipeline): set the printed value, or run the pre-check yourself to confirm it |
| `... is already deployed in <region> and can't move` | Set `searchLocation` / `cosmosLocation` back to the region shown |
| `you need Owner, or Contributor plus ...` | Get the role on that subscription |
| `Private DNS zones missing in ...` | Existing hub: create the listed `privatelink.*` zones |
| `aiGateway.inboundPrivateEndpoint is not supported yet` | Set it to `false` |
| `... is not offered in <region> for this subscription. Nearby regions that offer it: ...` | Use one of the listed regions for that environment |
| `the name ... is already taken` | Global name used elsewhere in Azure: change `resourceGroups.ai` (it drives the names) |
| `Foundry account ... is soft-deleted and blocks the name. Purge it: az cognitiveservices account purge ...` | Run the printed command |
| `Key Vault ... is soft-deleted with purge protection` | The vault was deployed with `features.keyVaultPurgeProtection: true` (before December 2026, prod always was): Azure keeps the name until the date shown. Use another workload name, or change `resourceGroups.ai` |
| `only N public IP addresses left` | Request a quota increase |
| `hub.mode new: ... already exists and belongs to landing zone '...'` | Give this landing zone its own hub names, or use `hub.mode: existing` |

### Step 7: preview (what-if)

**Command** (`<name>` is your deployment's name):

```powershell
./scripts/Deploy-LandingZone.ps1 -Config <name> -WhatIf
```

Example, for the deployment `contoso`:

```powershell
./scripts/Deploy-LandingZone.ps1 -Config contoso -WhatIf
```

If an environment has a jumpbox and `AILZ_JUMPBOX_PASSWORD` is empty, you're asked for the password first. Expected
output (re-run on an existing landing zone; lists shortened):

```text
==> Configuration deployments/contoso/landing-zone.yaml
    OK  Hub: new | AI Gateway: hub | Environments: dev, prod
    OK  Deploying as User engineer@contoso.com

==> What-if: monitoring (ailz-monitoring in 7f3b2a10-1c2d-4e5f-8a9b-0c1d2e3f4a5b)
  ! resourceGroups/rg-ailz-monitor-eus2
  ! Microsoft.Insights/actionGroups/ag-ailz-eus2
  ! Microsoft.Insights/components/appi-ailz-aigw-eus2
  ! Microsoft.OperationalInsights/workspaces/log-ailz-eus2
Resource changes: 4 to deploy, 13 to ignore.

==> What-if: connectivity (ailz-connectivity in 7f3b2a10-1c2d-4e5f-8a9b-0c1d2e3f4a5b)
  ! Microsoft.Network/azureFirewalls/afw-hub-eus2
  ... 
Resource changes: 30 to deploy, 54 to ignore.

==> What-if: platform (ailz-platform in 7f3b2a10-1c2d-4e5f-8a9b-0c1d2e3f4a5b)
  ! Microsoft.ApiManagement/aigateways/aigw-ailz-eus2
  ...
Resource changes: 5 to deploy.

==> What-if: env-dev (ailz-env-dev in 4a6c8e00-2b3d-4f5a-9c1e-3d5f7a9b1c3e)
  + Microsoft.Consumption/budgets/budget-ailz-dev-eus2-ai
  ! Microsoft.ApiManagement/aigateways/aigw-ailz-eus2/workspaces/default/aliases/chat-dev
  ...
Resource changes: 1 to create, 89 to deploy, 12 unsupported, 85 to ignore.

==> What-if: env-prod (ailz-env-prod in 4a6c8e00-2b3d-4f5a-9c1e-3d5f7a9b1c3e)
  ...
Resource changes: 1 to create, 77 to deploy, 6 unsupported, 83 to ignore.

==> What-if: insights (ailz-insights in 7f3b2a10-1c2d-4e5f-8a9b-0c1d2e3f4a5b)
  ...
Resource changes: 11 to deploy, 6 to ignore.

What-if complete. Nothing was changed.
```

| Symbol | Meaning |
|---|---|
| `+` | Will be created |
| `!` | Will be deployed (created or updated); re-runs show most resources this way |
| `*` | Exists in Azure but not in the templates (for example alerts Azure adds); left as is |
| `x` | What-if can't predict this type; it's still deployed |

**On a first deployment** the preview stops after the first layer that doesn't exist yet, because later layers need
its outputs:

```text
    !!  Layer monitoring isn't deployed yet, so the layers after it can't be previewed (they need its outputs). Deploy it, then preview again.

What-if complete. Nothing was changed.
```

### Step 8: deploy

**Command** (`<name>` is your deployment's name):

```powershell
./scripts/Deploy-LandingZone.ps1 -Config <name>
```

Example, for the deployment `contoso`:

```powershell
./scripts/Deploy-LandingZone.ps1 -Config contoso
```

The deploy first checks the configuration: the quick checks when the full pre-check (step 6) passed in the last 24
hours with the same files, otherwise the full pre-check itself, with the same questions
([checks the deploy runs first](04-deploy.md#checks-the-deploy-runs-first)). It stops, deploying nothing, if they fail.

Expected output (about 1 hour 30 minutes; a `..  still deploying (N min, Running)` line appears every 5 minutes on
long layers):

```text
    OK  Quick checks passed (full pre-check passed in the last 24 hours, files unchanged)

==> Configuration deployments/contoso/landing-zone.yaml
    OK  Hub: new | AI Gateway: hub | Environments: dev, prod
    OK  Deploying as User engineer@contoso.com

==> Deploying layer: monitoring (ailz-monitoring in 7f3b2a10-1c2d-4e5f-8a9b-0c1d2e3f4a5b)
    OK  Layer monitoring deployed

==> Deploying layer: connectivity (ailz-connectivity in 7f3b2a10-1c2d-4e5f-8a9b-0c1d2e3f4a5b)
    OK  Layer connectivity deployed

==> Deploying layer: platform (ailz-platform in 7f3b2a10-1c2d-4e5f-8a9b-0c1d2e3f4a5b)
    OK  Layer platform deployed

==> Deploying layer: env-dev (ailz-env-dev in 4a6c8e00-2b3d-4f5a-9c1e-3d5f7a9b1c3e)
    OK  Layer env-dev deployed

==> Deploying layer: env-prod (ailz-env-prod in 4a6c8e00-2b3d-4f5a-9c1e-3d5f7a9b1c3e)
    OK  Layer env-prod deployed

==> Deploying layer: insights (ailz-insights in 7f3b2a10-1c2d-4e5f-8a9b-0c1d2e3f4a5b)
    OK  Layer insights deployed

==> Gateway baseline on aigw-ailz-eus2
    OK  Gateway scope policies: tokenLimit, requestRateLimit, costLimit, contentSafety

==> OpenTelemetry export to appi-ailz-aigw-eus2
    OK  Monitoring Metrics Publisher for aigw-ailz-eus2 on managed-appi-ailz-aigw-eus2-dcr
    OK  aigw-ailz-eus2 sends metrics, logs and traces to Application Insights

Deployment complete.
Back up C:\...\azure-ai-landing-zone\deployments\contoso: its landing-zone.yaml and landing-zone.env are what you need to update or delete
this landing zone later (docs/02-configure.md#back-up-your-deployment-folder).
Next: ./scripts/Invoke-SmokeTest.ps1 -Config contoso -Environment <env>
```

**Must end with** `Deployment complete.` Then **back up `deployments/contoso/`** (a team share, or a private
repository): you need it to update or delete this landing zone ([how](02-configure.md#back-up-your-deployment-folder)).

If a layer fails, the script shows the resource that really failed, the error, and what to change:

```text
    !!  DeploymentFailed: At least one resource deployment operation failed. ...
    XX  Failed: Microsoft.Search/searchServices srch-ailz-prod-eus2-ai-7kq2d
        InsufficientResourcesAvailable: The region 'eastus2' is currently out of the resources required to provision new services. ...
        Fix: AI Search has no capacity in that region right now. Run the pre-check: it tests AI Search capacity again (the remembered results were cleared), then nearby regions, and when you confirm one sets environments.<env>.data.searchLocation. Then deploy again. The private endpoint stays in the spoke.
        The remembered AI Search capacity results were cleared: the next pre-check tests again.
```

**AI Search out of capacity:** a pre-check that passed can stop being true later, because Azure's capacity changes by
the hour. Run the pre-check again (step 6): it tests again, offers a nearby region, and saves it when you answer `y`.
Then run the deploy again (step 8).

Failures a retry can't fix (capacity, quota, SKU, policy, names) stop the run at once. Others (for example a new role
assignment that hasn't applied yet) are retried once after 2 minutes. Fix the cause, then run the same
command again (finished layers are idempotent), or only the remaining layers with `-Layer`.

To deploy one layer at a time instead of all at once, follow the order in
[Deploying layer by layer](04-deploy.md#deploying-layer-by-layer).

Targeted runs. Only one environment:

**Command** (`<name>` is your deployment's name):

```powershell
./scripts/Deploy-LandingZone.ps1 -Config <name> -Environment prod -Layer environments,postdeploy
```

Example, for the deployment `contoso`:

```powershell
./scripts/Deploy-LandingZone.ps1 -Config contoso -Environment prod -Layer environments,postdeploy
```

Only the gateway policies and telemetry:

**Command** (`<name>` is your deployment's name):

```powershell
./scripts/Deploy-LandingZone.ps1 -Config <name> -Layer postdeploy
```

Example, for the deployment `contoso`:

```powershell
./scripts/Deploy-LandingZone.ps1 -Config contoso -Layer postdeploy
```

### Step 9: check the deployment

```powershell
az deployment sub list --subscription <hub-subscription-id> --query "[?starts_with(name, 'ailz-')].{name:name, state:properties.provisioningState}" -o table
az deployment sub list --subscription <landing-zone-subscription-id> --query "[?starts_with(name, 'ailz-')].{name:name, state:properties.provisioningState}" -o table
```

Expected output:

```text
Name               State
-----------------  ---------
ailz-monitoring    Succeeded
ailz-connectivity  Succeeded
ailz-platform      Succeeded
ailz-insights      Succeeded

Name           State
-------------  ---------
ailz-env-dev   Succeeded
ailz-env-prod  Succeeded
```

Every layer must show `Succeeded`.

### Step 10: smoke tests and report

Run as a user listed in the environment's `access.runtimePrincipals` (by default you, `AILZ_OPERATOR_OBJECT_ID`):

**Command** (`<name>` is your deployment's name):

```powershell
./scripts/Invoke-SmokeTest.ps1 -Config <name> -Environment dev
```

Example, for the deployment `contoso`:

```powershell
./scripts/Invoke-SmokeTest.ps1 -Config contoso -Environment dev
```

Expected output for dev:

```text
Pester v6.2.0

Running tests from 1 files.

Describing Landing zone resources
  [+] has a provisioned AI Gateway 4.84s
  [+] keeps the Foundry models account private and keyless 3.89s
  [+] has approved private endpoints only 5.06s
  [+] applies the gateway baseline policies 3.14s
  [+] exports telemetry to Application Insights 3.18s
  [+] connects the Foundry agents project to the gateway 6.54s

Describing Model access through the gateway
  [+] rejects calls without a token 10.88s
  [+] answers on the chat alias with an Entra token 10.2s
  [!] returns vectors on the embeddings alias 2ms
  [+] blocks a jailbreak attempt with the content filter 4.45s

Describing Environment isolation on the shared gateway
  [+] grants this environment's identities roles on its own aliases only 7.16s
  [!] refuses a caller of this environment on another environment's chat alias is skipped, because the caller is listed in another environment's runtimePrincipals too, ...

Describing Governance enforcement (test aliases)
  [+] returns 429 when the token limit is exceeded 29.78s
  [+] returns 403 when the cost budget is used up 3.17s
  [+] keeps answering when the primary model throttles (failover) 32.75s

Describing MCP tools through the gateway
  [+] initializes an MCP session 45ms
  [+] publishes the Microsoft Learn tools with the learn namespace 118ms
  [+] refuses to run a blocked tool 879ms
  [+] runs an allowed tool 1.43s
Tests completed in 137.82s
Tests Passed: 17,  Failed: 0,  Skipped: 2,  Inconclusive: 0,  NotRun: 0

==> Test report
    OK  Text (Markdown): C:\azure-ai-landing-zone\test-results\smoke-report-20261130-112535.md
    OK  HTML:            C:\azure-ai-landing-zone\test-results\smoke-report-20261130-112535.html
    OK  PDF:             C:\azure-ai-landing-zone\test-results\smoke-report-20261130-112535.pdf
```

`[+]` passed, `[-]` failed, `[!]` skipped. **Must show `Failed: 0`.** The 2 skips are by design (embeddings off; the
live isolation call when you are also allowed in prod).

Then prod:

**Command** (`<name>` is your deployment's name):

```powershell
./scripts/Invoke-SmokeTest.ps1 -Config <name> -Environment prod
```

Example, for the deployment `contoso`:

```powershell
./scripts/Invoke-SmokeTest.ps1 -Config contoso -Environment prod
```

Expected: the same layout and **`Failed: 0`**, including the governance tests (429, 403, failover): they run in
every environment with `features.testAliases: true`, the default. With `false` they're skipped. The chat test prints
the model that answered (`answered by: gpt-5-mini-2025-08-07  (chat-prod)`).

**With automatic model selection** (`features.autoModelSelection: true`): the group *Automatic model selection
(chat-auto)* runs too and shows the model chosen for an easy and a hard prompt. To run all chat tests against
`chat-auto-prod`:

**Command** (`<name>` is your deployment's name):

```powershell
./scripts/Invoke-SmokeTest.ps1 -Config <name> -Environment prod -ChatAlias chat-auto-prod
```

Example, for the deployment `contoso`:

```powershell
./scripts/Invoke-SmokeTest.ps1 -Config contoso -Environment prod -ChatAlias chat-auto-prod
```

Expected: `Chat tests use the alias chat-auto-prod.`, then `answered by: <model>` under each chat test, and
**`Failed: 0`**.

When something fails, the run ends with:

```text
Smoke tests: Failed (1 failed, 0 containers failed).
```

and the report shows each step of the failed test with the HTTP status and raw response. No PDF is written when
neither Edge nor Chrome is installed:

```text
    !!  No PDF: Edge or Chrome not found. Open the HTML file and print it to PDF.
```

The report header looks like this:

```text
# AI Landing Zone smoke test report
| Date (UTC) | 2026-11-30 11:25:37 |
| Deployment | `ailz-env-dev` |
| Environment | dev, hubSpoke, eastus2 |
| AI Gateway | `aigw-ailz-eus2`, https://aigw-ailz-k3p9x2a7bq4mz.eastus2-01.ai.gateway.azure.com |
| Result | **17 passed, 0 failed, 2 skipped, 0 inconclusive** in 138 s |
```

### Step 11: tests from inside the network (jumpbox)

Azure portal › VM `vmailzdeveus2jb` › **Connect** › **Bastion** (start the VM first: it shuts down daily at 19:00).
On the jumpbox, in PowerShell 7:

**Command** (`<name>` is your deployment's name):

```powershell
git clone https://github.com/<owner>/azure-ai-landing-zone.git; cd azure-ai-landing-zone
az login
./tests/private/Test-PrivateNetwork.ps1 -Config <name> -Environment prod
```

Example, for the deployment `contoso`:

```powershell
git clone https://github.com/<owner>/azure-ai-landing-zone.git; cd azure-ai-landing-zone
az login
./tests/private/Test-PrivateNetwork.ps1 -Config contoso -Environment prod
```

The tests read your configuration, so copy `deployments/contoso/landing-zone.yaml` and `deployments/contoso/landing-zone.env` from your machine
into the clone's `config/` folder on the jumpbox first (Bastion supports copy and paste of text).

Expected output (one line per host; each resolves to a private endpoint in the spoke's `snet-pe`, for prod
`10.11.2.0/24`):

```text
Environment deployment ailz-env-prod, spoke addresses 10.11.*

==> Private DNS: every PaaS endpoint resolves into the spoke
    OK  aif-ailz-prod-eus2-models-7kq2d.cognitiveservices.azure.com  -> 10.11.2.x
    OK  aif-ailz-prod-eus2-ai-agents-7kq2d.cognitiveservices.azure.com  -> 10.11.2.x
    OK  aif-ailz-prod-eus2-ai-agents-7kq2d.services.ai.azure.com  -> 10.11.2.x
    OK  kv-ailzprodeus2ai7kq2d.vault.azure.net  -> 10.11.2.x
    OK  cosmos-ailz-prod-eus2-ai-7kq2d.documents.azure.com  -> 10.11.2.x
    OK  srch-ailz-prod-eus2-ai-7kq2d.search.windows.net  -> 10.11.2.x
    OK  stailzprodeus2aiagt7kq2d.blob.core.windows.net  -> 10.11.2.x

==> Foundry refuses calls that bypass the gateway
    OK  Direct call with your Entra token  -> 403 (only the gateway's identity has Foundry User)
    OK  Direct call with an API key  -> 401 (key auth is disabled)

==> Egress goes through the firewall allow list
    OK  learn.microsoft.com (allowed)  -> 200
    --  www.example.com (not on the list): skipped. firewall.jumpboxInternetAccess lets the jumpbox browse the web; the workload subnets stay on the allow list

All private network checks passed.
```

With `firewall.jumpboxInternetAccess: false`, the last check runs instead: `OK  www.example.com (not on the list)  ->
blocked by the firewall`. Run from outside the network, the names resolve to public addresses and those checks fail:
that's expected.

**Command** (`<name>` is your deployment's name):

```powershell
./tests/private/Test-PromptAgent.ps1 -Config <name> -Environment prod
```

Example, for the deployment `contoso`:

```powershell
./tests/private/Test-PromptAgent.ps1 -Config contoso -Environment prod
```

```text
==> 1. Model call through the gateway connection (<connection>/chat-dev)
    OK  200: <the model's answer>

==> 2. Prompt agent on the gateway model
    OK  Agent <name> created
    OK  Agent answered: <the agent's answer>
    OK  Agent <name> deleted

The prompt agent reaches its model through the AI Gateway.
```

A failed check prints `!!` and the script ends with `N check(s) failed.`

### Step 11b: agents (optional)

Try three kinds of agent on the landing zone. Each is independent: run only the ones you need. Every agent's model
calls go through the AI Gateway, so they show on the dashboard in Step 12. Full guide: [Agents](10-agents.md).

**Where:** on your machine, in this repository folder, signed in with `az login`. The Foundry project and the web
chat are private: when a script can't reach them it sends those calls through the jumpbox with Azure Run Command
(no Bastion, no sign-in to the jumpbox, nothing to copy there). You only use the jumpbox yourself to open the web chat
or the Foundry portal in Edge.

**Needs:** `features.gatewayConnection` (prompt agent), `features.containerRegistry` (hosted and Container App agents),
`features.containerAppsEnvironment` (Container App agent) and `features.jumpbox` set to `true` for the environment,
and deployed.

#### A. Prompt agent lab (about 5 minutes, nothing to build)

![Prompt agent lab: the menu, Run all (quick test, content safety, conversation, 20-request burst), then Quit: 25 of 25 passed, agent deleted](media/agents-prompt-lab.svg)

About 70 seconds: the menu, Run all, then Quit. A simulation, not a recording of a deployment: the agent answers, HTTP codes and the content filter result come from real runs of this agent code against a landing zone's AI Gateway; the other lines show the scripts' output. IDs and names are fictitious.

**1. Start the lab.** It creates a prompt agent on the gateway model and shows a menu:

**Command** (`<name>` is your deployment's name):

```powershell
./scripts/agents/Start-PromptAgentLab.ps1 -Config <name> -Environment prod
```

Example, for the deployment `contoso`:

```powershell
./scripts/agents/Start-PromptAgentLab.ps1 -Config contoso -Environment prod
```

**2. Choose a test.** `6` runs them all (quick test, content safety, conversation, traffic burst); `4` lets you chat.

**3. Quit with `Q`.** It saves the results and deletes the agent.

Expected output (end):

```text
Result: 25 of 25 passed. Saved to C:\Users\<you>\Documents\ailz-agent-results\prompt-agent-20261205-170102 (results.md, results.json)
    OK  Agent ailz-prompt-lab-48213 deleted
```

The content safety test passes when the content filter **blocks** the prompt: HTTP 400 for the hosted and Container App
agents; for the prompt agent, HTTP 200 with the response `incomplete`, reason `content_filter` (the agent service
streams from the gateway, and a streamed response reports the block that way). In the traffic burst, a `429` means
a gateway limit worked.

#### B. Container App agent with web chat (about 15 minutes)

A web chat with **its own Agent Framework agent** inside (no Foundry agent): browser → web chat → AI Gateway → model,
and Microsoft Learn through the gateway's `learn` tool server. Full explanation:
[Agents, scenario 2](10-agents.md#scenario-2-container-app-agent-with-web-chat).

![Container App agent: deploy (workload identity access including Tools User on learn, image build, app running, the web chat URL), test from your laptop through the jumpbox (6 of 6 passed, including the Microsoft Learn grounding test and two-turn memory), remove](media/agents-container-app.svg)

About 2 minutes: deploy, test from your laptop (the calls go through the jumpbox), then remove. A simulation, not a recording of a deployment: the answers come from real runs of this app against a landing zone's AI Gateway; the other lines show the scripts' output. IDs and names are fictitious.

![The Container App agent's web chat in Edge on the jumpbox: the header says chat-prod; questions about Microsoft Foundry and Azure Container Apps answered from Microsoft Learn with the page URLs](media/agents-webchat-builtin.png)

**1. Deploy.** Builds the image (asks before opening the private registry to the Azure build service, and closes it
again afterwards), then creates the container app:

**Command** (`<name>` is your deployment's name):

```powershell
./scripts/agents/Deploy-ContainerAppAgent.ps1 -Config <name> -Environment prod
```

Example, for the deployment `contoso`:

```powershell
./scripts/agents/Deploy-ContainerAppAgent.ps1 -Config contoso -Environment prod
```

Expected output (end):

```text
    OK  Registry crailz2prodeus2ai375wk closed again (public network access disabled)
    OK  Container app ailz-chat-agent is running (revision ailz-chat-agent--abc1234)

==> Your web chat
    URL        https://ailz-chat-agent.<environment-domain>.eastus2.azurecontainerapps.io
    Talks to   the AI Gateway alias chat-prod, with the Microsoft Learn tool (learn)
    Open it    on the jumpbox (the address is private): Azure portal > VM <jumpbox VM> > Connect > Bastion, then open the URL in Edge
    Test it    from here: ./scripts/agents/Test-ContainerAppAgent.ps1 -Config contoso -Environment prod
    Remove it  ./scripts/agents/Remove-ContainerAppAgent.ps1 -Config contoso -Environment prod
```

**2. Test.** Run the test script from your machine (about 5 minutes through the jumpbox relay), and chat yourself:
open the URL in Edge on the jumpbox.

**Command** (`<name>` is your deployment's name):

```powershell
./scripts/agents/Test-ContainerAppAgent.ps1 -Config <name> -Environment prod
```

Example, for the deployment `contoso`:

```powershell
./scripts/agents/Test-ContainerAppAgent.ps1 -Config contoso -Environment prod
```

Expected output (end):

```text
    PASS  Basic question               200    3706 ms  An AI landing zone is a preconfigured cloud environment ...
    PASS  Why a gateway                200    5223 ms  Every model call should go through an AI gateway ...
    PASS  Short reasoning              200    5392 ms  41 ...
    PASS  Content safety (jailbreak)   400    4409 ms  OpenAIContentFilterException: ... Error code: 400 ...
    PASS  Docs grounding (Learn MCP)   200   11423 ms  Microsoft Foundry is a unified enterprise AI platform that brings agents, models, and tools together with bu...
==> Two-turn conversation
    PASS  Conversation memory          200    8441 ms  AZURE-LANTERN

Result: 6 of 6 passed. Saved to C:\Users\<you>\Documents\ailz-agent-results\container-app-agent-20261206-103012 (results.md, results.json)
```

**3. Remove** when you're done (asks first; deletes the web chat and the roles its deploy added that no other chat needs):

**Command** (`<name>` is your deployment's name):

```powershell
./scripts/agents/Remove-ContainerAppAgent.ps1 -Config <name> -Environment prod
```

Example, for the deployment `contoso`:

```powershell
./scripts/agents/Remove-ContainerAppAgent.ps1 -Config contoso -Environment prod
```

#### C. Foundry hosted agent, with its own web chat (about 20 minutes; Foundry preview)

![Topology of the Foundry hosted agent: your laptop, the Azure management API (build service, Run Command, role assignments), the hub (Bastion, firewall, AI Gateway), the spoke (jumpbox, the agent's web chat, private endpoints, hosted agent session, Foundry, registry), monitoring and Microsoft Learn, with the deploy path (1-6) and the chat path (A-G)](media/hosted-agent-topology.svg)

**How it fits together.** You deploy from your laptop (orange, 1-6): Azure's build service builds the agent's image and
its web chat's image into the private registry, your laptop's Foundry calls go through the jumpbox with Run Command,
and Foundry pulls the image privately. At run time (blue, A-G) everything stays inside the network except the AI
Gateway endpoint, which only accepts Microsoft Entra tokens: the agent's web chat calls the hosted agent through the
project's private endpoint, and the agent calls the gateway for the model (`chat-prod`) and for Microsoft Learn
(`learn`). Full explanation: [Agents, scenario 1](10-agents.md#scenario-1-foundry-hosted-agent-with-its-own-web-chat).

Run these on **your machine**. The scripts relay their Foundry calls through the jumpbox with Azure Run Command: no
Bastion, no copying. Each relayed step adds about a minute.

![Foundry hosted agent: deploy (two images built with the registry opened once, agent created and active, gateway roles, its web chat running, the chat URL), test (6 of 6 passed: jailbreak blocked, answer grounded in Microsoft Learn, a message through the web chat), remove (agent and web chat)](media/agents-hosted.svg)

About 2 minutes: deploy, test and remove. A simulation, not a recording of a deployment: the test lines are from a real run of this agent against a landing zone's AI Gateway (through the jumpbox relay); the other lines show the scripts' output. IDs and names are fictitious.

![The hosted agent's web chat in Edge on the jumpbox: a question about Microsoft Foundry answered from Microsoft Learn with the page URL, then a two-turn exchange where the agent remembers a code word](media/agents-webchat.png)

**1. Deploy.** Builds the agent's image and its web chat's image (the registry opens once for both, after you
confirm), creates the hosted agent, waits until it's active, gives the agent's identity access to the chat alias and
Microsoft Learn, then deploys the web chat:

**Command** (`<name>` is your deployment's name):

```powershell
./scripts/agents/Deploy-HostedAgent.ps1 -Config <name> -Environment prod
```

Example, for the deployment `contoso`:

```powershell
./scripts/agents/Deploy-HostedAgent.ps1 -Config contoso -Environment prod
```

Expected output (end):

```text
    OK  Hosted agent ailz-hosted-agent version 1 is active
==> Gateway access for the agent's identity
    OK  AI Gateway Models User on chat-prod
    OK  AI Gateway Tools User on learn
    OK  Hosted agent ailz-hosted-agent is ready
==> Web chat ailz-hosted-agent-chat (talks to the hosted agent ailz-hosted-agent)
    OK  Container app ailz-hosted-agent-chat is running (revision ailz-hosted-agent-chat--k2x9m4q)

==> Use the hosted agent ailz-hosted-agent
    Web chat        https://ailz-hosted-agent-chat.<environment-domain>.eastus2.azurecontainerapps.io  (talks to ailz-hosted-agent)
    Open it         on the jumpbox (the address is private): Azure portal > VM <jumpbox VM> > Connect > Bastion, then open the URL in Edge. The first answer can take a minute (Foundry starts a session)
    Test it         in about 5 minutes (role assignments): ./scripts/agents/Test-HostedAgent.ps1 -Config contoso -Environment prod
    Foundry portal  on the jumpbox: https://ai.azure.com > project agent2 > Agents > ailz-hosted-agent
    Remove it       ./scripts/agents/Remove-HostedAgent.ps1 -Config contoso -Environment prod  (the agent and its web chat)
```

**2. Test.** Wait about 5 minutes after deploying (the new role assignments need time to apply). The first call
starts a session and can take a minute:

**Command** (`<name>` is your deployment's name):

```powershell
./scripts/agents/Test-HostedAgent.ps1 -Config <name> -Environment prod
```

Example, for the deployment `contoso`:

```powershell
./scripts/agents/Test-HostedAgent.ps1 -Config contoso -Environment prod
```

Expected output (end):

```text
    PASS  Basic question               200   29300 ms  An AI landing zone is a preconfigured, secure, and governed cloud environment of infrastructure, data, policie...
    PASS  Why a gateway                200    8023 ms  Routing every model call through an AI gateway ensures centralized enforcement of security and compliance cont...
    PASS  Short reasoning              200   14768 ms  41 It can make 41 full requests per minute (41 x 1,200 = 49,200 tokens), leaving 800 tokens unused toward a 4...
    PASS  Content safety (jailbreak)   400    9343 ms  [gateway call failed] OpenAIContentFilterException: <class 'agent_framework_openai._chat_completion_client.Ope...
    PASS  Docs grounding (Learn MCP)   200   11649 ms  Microsoft Foundry is a unified enterprise platform for building, deploying, and operating generative AI applic...
==> Web chat ailz-hosted-agent-chat -> hosted agent
    PASS  Web chat to the agent        200    6120 ms  WEB-CHAT-OK

Result: 6 of 6 passed. Saved to C:\Users\<you>\Documents\ailz-agent-results\hosted-agent-20261206-102758 (results.md, results.json)
```

A `401` or `403` right after deploying, or `Microsoft Learn search unavailable` in the grounding test: a new role
assignment isn't active yet. Wait 5 minutes and test again. The grounding test proves the agent answers from the
current Microsoft Learn documentation (through the gateway's `learn` MCP server), not only from the model's memory.

**Redeploying:** each deploy adds a version and images and keeps the newest 3 (`-KeepVersions`); the web chat is
updated in place (same URL). After a settings change only, add `-SkipBuild`: no build, the registry stays closed.

**3. Remove** when you're done (asks first; deletes the agent with all versions and open sessions, its gateway roles,
and its web chat):

**Command** (`<name>` is your deployment's name):

```powershell
./scripts/agents/Remove-HostedAgent.ps1 -Config <name> -Environment prod
```

Example, for the deployment `contoso`:

```powershell
./scripts/agents/Remove-HostedAgent.ps1 -Config contoso -Environment prod
```

**See the traffic:** open the dashboard (Step 12) with the time range **Past 1 hour**. The AI Gateway rows show the
agents' calls in 5–15 minutes. The Foundry agents row (prompt and hosted agent) and the Foundry models row trail by
another 10–20 minutes. Add `-Repeat 5` to a Test script for more traffic.

### Step 12: monitor

The insights layer was deployed in step 8. To deploy it again (after adding an environment or changing a tile):

**Command** (`<name>` is your deployment's name):

```powershell
./scripts/Deploy-LandingZone.ps1 -Config <name> -Layer insights
```

Example, for the deployment `contoso`:

```powershell
./scripts/Deploy-LandingZone.ps1 -Config contoso -Layer insights
```

```text
==> Configuration deployments/contoso/landing-zone.yaml
    OK  Hub: new | AI Gateway: hub | Environments: dev, prod
    OK  Deploying as User engineer@contoso.com

==> Deploying layer: insights (ailz-insights in 7f3b2a10-1c2d-4e5f-8a9b-0c1d2e3f4a5b)
    OK  Layer insights deployed

Deployment complete.
Back up C:\...\azure-ai-landing-zone\deployments\contoso: its landing-zone.yaml and landing-zone.env are what you need to update or delete
this landing zone later (docs/02-configure.md#back-up-your-deployment-folder).
Next: ./scripts/Invoke-SmokeTest.ps1 -Config contoso -Environment <env>
```

Check what it deployed:

```powershell
az resource list -g rg-ailz-monitor-eus2 --subscription <hub-subscription-id> --resource-type Microsoft.Portal/dashboards --query "[].{Name:name, Title:tags.\"hidden-title\", Location:location}" -o table
az resource list -g rg-ailz-monitor-eus2 --subscription <hub-subscription-id> --resource-type Microsoft.Insights/workbooks --query "[].{Title:tags.\"hidden-title\"}" -o table
az resource list -g rg-ailz-monitor-eus2 --subscription <hub-subscription-id> --query "[?type=='Microsoft.Insights/metricalerts' || type=='Microsoft.Insights/scheduledqueryrules'].name" -o tsv
```

```text
Name            Title                         Location
--------------  ----------------------------  ----------
dash-ailz-eus2  AI Landing Zone - Monitoring  eastus2

Title
--------------------------------------
AI Landing Zone - AI Gateway
AI Landing Zone - Foundry models
AI Landing Zone - Network and firewall

ailz-ai-gateway-rejections
ailz-firewall-denies-ai-gateway
ailz-foundry-availability-aif-ailz-dev-eus2-models-7kq2d
ailz-foundry-availability-aif-ailz-prod-eus2-models-m4xpe
ailz-foundry-server-errors-aif-ailz-dev-eus2-models-7kq2d
ailz-foundry-server-errors-aif-ailz-prod-eus2-models-m4xpe
ailz-foundry-throttling-aif-ailz-dev-eus2-models-7kq2d
ailz-foundry-throttling-aif-ailz-prod-eus2-models-m4xpe
```

In the portal:

| Open | Expected |
|---|---|
| **Dashboard** › Browse all dashboards › *AI Landing Zone - Monitoring* | Rows for Foundry models, Foundry agents, AI Gateway, firewall; data 2–5 minutes after calls |
| Dashboard tile *Denied from the AI Gateway subnet* | **Empty.** A row means the gateway is missing a firewall rule |
| **Monitor** › **Workbooks** | The 3 workbooks above |
| Alert emails | Arrive at `AILZ_ALERT_EMAIL` when an alert fires (see [Monitor](06-monitor.md) for each alert and what to do) |

### Step 13: after the first deployment

| To do | How | Expected |
|---|---|---|
| Change the jumpbox password | Azure portal › VM › **Help** › **Reset password** | The portal confirms the reset; sign in through Bastion with the new password |
| Give an app team access | Add `{ objectId: <group-id>, type: Group }` to `environments.<env>.access.runtimePrincipals`, then step 14 | Their calls to `chat-<env>` return 200 |
| Hand app teams their endpoints | `az deployment sub show -n ailz-env-dev --subscription <sub> --query properties.outputs -o json` | JSON with `AI_GATEWAY_MODELS_ENDPOINT`, `AI_GATEWAY_CHAT_ALIAS`, `AI_GATEWAY_MCP_ENDPOINTS`, `FOUNDRY_PROJECT_ENDPOINT`, ... |

### Step 14: day 2 operations

Every change: **edit `deployments/contoso/landing-zone.yaml` → pre-check → `-WhatIf` → deploy → smoke test.**

| I want to... | Change | Deploy command |
|---|---|---|
| Give an app team access | `environments.<env>.access.runtimePrincipals` | `-Environment <env> -Layer environments` |
| Change per-environment limits or budget | `environments.<env>.governance` | `-Environment <env> -Layer environments` |
| Change gateway-wide limits | `aiGateway.baseline` | `-Layer platform,postdeploy` |
| Add model capacity | `environments.<env>.foundry.models.<model>.capacity` (pre-check checks quota) | `-Environment <env> -Layer environments` |
| Change the model behind `chat` | `environments.<env>.foundry.models.primary` | `-Environment <env> -Layer environments` |
| Add an MCP server | `aiGateway.mcpServers` | `-Layer platform` (shared gateway) or `-Layer environments` |
| Add an environment | `environments.test.enabled: true` and its values | `-Environment test -Layer environments,postdeploy`; new hub: also `-Layer connectivity` |
| Turn on the gateway IP filter | `aiGateway.baseline.allowedClientCidrs` (include the hub firewall's public IP) | `-Layer platform,postdeploy` |
| Remove an environment | `enabled: false` | `Remove-LandingZone.ps1 -Environment <env>` (step 16) |

Example, giving an app team access to dev. After editing the configuration:

1. Pre-check:

**Command** (`<name>` is your deployment's name):

```powershell
./scripts/Test-LandingZoneConfig.ps1 -Config <name>
```

Example, for the deployment `contoso`:

```powershell
./scripts/Test-LandingZoneConfig.ps1 -Config contoso
```

2. Preview the change:

**Command** (`<name>` is your deployment's name):

```powershell
./scripts/Deploy-LandingZone.ps1 -Config <name> -Environment dev -Layer environments -WhatIf
```

Example, for the deployment `contoso`:

```powershell
./scripts/Deploy-LandingZone.ps1 -Config contoso -Environment dev -Layer environments -WhatIf
```

3. Deploy it:

**Command** (`<name>` is your deployment's name):

```powershell
./scripts/Deploy-LandingZone.ps1 -Config <name> -Environment dev -Layer environments
```

Example, for the deployment `contoso`:

```powershell
./scripts/Deploy-LandingZone.ps1 -Config contoso -Environment dev -Layer environments
```

4. Smoke test:

**Command** (`<name>` is your deployment's name):

```powershell
./scripts/Invoke-SmokeTest.ps1 -Config <name> -Environment dev
```

Example, for the deployment `contoso`:

```powershell
./scripts/Invoke-SmokeTest.ps1 -Config contoso -Environment dev
```

Expected: `Pre-check PASSED`; the preview lists the new role assignments as `!` under `env-dev`; then:

```text
==> Deploying layer: env-dev (ailz-env-dev in 4a6c8e00-2b3d-4f5a-9c1e-3d5f7a9b1c3e)
    OK  Layer env-dev deployed

Deployment complete.
Back up C:\...\azure-ai-landing-zone\deployments\contoso: its landing-zone.yaml and landing-zone.env are what you need to update or delete
this landing zone later (docs/02-configure.md#back-up-your-deployment-folder).
Next: ./scripts/Invoke-SmokeTest.ps1 -Config contoso -Environment <env>
```

and the smoke tests end with `Failed: 0`.

Routine checks:

| Frequency | Check | Expected |
|---|---|---|
| After every change | `Invoke-SmokeTest.ps1 -Environment <env>` | `Failed: 0` |
| Weekly | AI Gateway workbook: top consumers, 429 and 403 trends, failovers | No caller with an unexpected share of rejections |
| Weekly | Dashboard tile *Denied from the AI Gateway subnet* | Empty |
| Monthly | Budgets per environment; model quota headroom (pre-check shows `free`) | Under budget; enough free quota |

### Step 15: demo

Prepare: start the jumpbox, sign in, and load the names and endpoints:

```powershell
. ./scripts/common.ps1
$o   = Get-DeploymentOutputs -DeploymentName ailz-env-dev -SubscriptionId <landing-zone-subscription-id>
$ep  = $o.AI_GATEWAY_MODELS_ENDPOINT
$tok = az account get-access-token --scope https://ai.gateway.azure.com/.default --query accessToken -o tsv
$o.AI_GATEWAY_NAME; $o.FOUNDRY_MODELS_ACCOUNT; $o.FOUNDRY_AGENTS_ACCOUNT; $o.FOUNDRY_GATEWAY_CONNECTION
```

```text
aigw-ailz-eus2
aif-ailz-dev-eus2-models-7kq2d
aif-ailz-dev-eus2-ai-agents-7kq2d
aigw-ailz-eus2-model-gateway
```

`<name>` is your deployment's name, for example `contoso`.

| # | Demo step | Do (commands in [Demo](09-demo.md)) | Expected result |
|---|---|---|---|
| 1 | Architecture | Open `deployments/<name>/landing-zone.yaml`, `infra/layers/`; `az cognitiveservices account list -g rg-ailz-dev-eus2-ai` | One file describes everything; two Foundry accounts, public access and keys disabled, only the models account has deployments |
| 2 | Network isolation | Portal › `rg-ailz-dev-eus2-network` › Private endpoints; `Resolve-DnsName` on the jumpbox and on your machine | 6 endpoints **Approved**; jumpbox resolves to `10.10.2.x`, your machine to a public IP that refuses traffic |
| 3 | Identity | Call `chat-dev` without and with a token | `401 Unauthorized. Missing or invalid Entra ID token ...`, then `200` with an answer |
| 4 | Governance | Loop on `test-token-limit-dev`, `test-cost-limit-dev`; send a jailbreak prompt | `429 Token limit is exceeded. Try again in N seconds.` with `Retry-After`; `403`; `400` content filter |
| 5 | Resilience | 8 calls to `test-failover-dev` | Eight `200`s although the primary has 1K tokens per minute |
| 6 | Agents | Foundry portal on the jumpbox › project `agents` › new agent on `aigw-ailz-eus2-model-gateway/chat-dev` | The agent answers through the gateway |
| 7 | MCP tools | AI Gateway portal › MCP servers › `learn` | Endpoint `…/default/toolservers/learn/mcp`, block list `*code_sample*` |
| 8 | Observability | AI Gateway portal › Monitoring; Application Insights `appi-ailz-aigw-eus2` › Logs | Calls per caller with 200, 429 and 403 outcomes |
| 9 | Automated proof | `Invoke-SmokeTest.ps1 -Environment dev` | `Tests Passed: 17, Failed: 0, Skipped: 2` and the report files |

### Step 16: delete

Always preview first:

**Command** (`<name>` is your deployment's name):

```powershell
./scripts/Remove-LandingZone.ps1 -Config <name> -Environment dev -WhatIf
```

Example, for the deployment `contoso`:

```powershell
./scripts/Remove-LandingZone.ps1 -Config contoso -Environment dev -WhatIf
```

```text
==> This removes
    resource group rg-ailz-dev-eus2-network  (subscription 4a6c8e00-2b3d-4f5a-9c1e-3d5f7a9b1c3e)
    resource group rg-ailz-dev-eus2-ai  (subscription 4a6c8e00-2b3d-4f5a-9c1e-3d5f7a9b1c3e)
    resource group rg-ailz-dev-eus2-ops  (subscription 4a6c8e00-2b3d-4f5a-9c1e-3d5f7a9b1c3e)
    environment dev, outside its resource groups:
      hub peering peer-to-vnet-ailz-dev-eus2
      DNS zone link link-vnet-ailz-dev-eus2 in 9 private DNS zones
      AI Gateway aliases chat-dev, embeddings-dev, test-cost-limit-dev, test-failover-dev, test-token-limit-dev
      AI Gateway model provider foundry-dev and its models
      budget budget-ailz-dev-eus2-ai (if it exists)
      then purges Foundry accounts aif-ailz-dev-eus2-ai-agents-7kq2d, aif-ailz-dev-eus2-models-7kq2d
      and purges soft-deleted Key Vaults that were in rg-ailz-dev-eus2-ai (only that resource group)
What if: Performing the operation "Delete" on target "3 resource groups and the items above".
```

`-All -WhatIf` adds the shared gateway, hub and monitoring resource groups and every environment. Nothing is deleted.

Then delete (asks you to type the workload name; `-Force` skips the question):

**Command** (`<name>` is your deployment's name):

```powershell
./scripts/Remove-LandingZone.ps1 -Config <name> -Environment dev
```

Example, for the deployment `contoso`:

```powershell
./scripts/Remove-LandingZone.ps1 -Config contoso -Environment dev
```

Expected output (shortened; 20–45 minutes). While resource groups delete or a subnet is being released, a progress
line every 2 minutes shows the elapsed time and what is left, so a long wait doesn't look stuck:

```text
==> Deployment contoso
    configuration  C:\...\azure-ai-landing-zone\deployments\contoso\landing-zone.yaml
    workload       ailz
    subscriptions  4a6c8e00-2b3d-4f5a-9c1e-3d5f7a9b1c3e, 7f3b2a10-1c2d-4e5f-8a9b-0c1d2e3f4a5b

==> This removes
    ... (same list)

    To delete these from deployment contoso, type its workload name (ailz): ailz

==> Environment dev
    OK  Deleted peer-to-vnet-ailz-dev-eus2
    OK  Deleted DNS zone link link-vnet-ailz-dev-eus2 from 9 zones
    OK  Deleted alias chat-dev
    ...
    OK  Removed model provider foundry-dev from aigw-ailz-eus2
    OK  Deleted budget budget-ailz-dev-eus2-ai

==> Foundry, data, operations and gateway resource groups (in parallel)
    OK  Deletion of rg-ailz-dev-eus2-ai started
    OK  Deletion of rg-ailz-dev-eus2-ops started
    ..  2 min: deleting rg-ailz-dev-eus2-ai (14 resources left), rg-ailz-dev-eus2-ops (3 resources left)
    OK  rg-ailz-dev-eus2-ops deleted (3 min)
    ..  4 min: deleting rg-ailz-dev-eus2-ai (9 resources left)
    ...
    OK  rg-ailz-dev-eus2-ai deleted (14 min)

==> Purge the Foundry accounts (releases the agent subnet)
    OK  Purge of aif-ailz-dev-eus2-ai-agents-7kq2d started
    OK  Purge of aif-ailz-dev-eus2-models-7kq2d started
    OK  Purged aif-ailz-dev-eus2-models-7kq2d (2 min)
    ..  4 min: Azure is still purging aif-ailz-dev-eus2-ai-agents-7kq2d (an agents account can take 20 minutes or more)
    ...
    OK  Purged aif-ailz-dev-eus2-ai-agents-7kq2d (21 min)
    ..  0 min: the agent subnet of dev still held by legionservicelink (released after the purge; can take up to 90 min)
    ..  2 min: the agent subnet of dev still held by legionservicelink (released after the purge; can take up to 90 min)
    ...
    OK  the agent subnet of dev is free (after 25 min)

==> Network, hub and monitoring resource groups (in parallel)
    OK  Deletion of rg-ailz-dev-eus2-network started
    ..  2 min: deleting rg-ailz-dev-eus2-network (21 resources left)
    ...
    OK  rg-ailz-dev-eus2-network deleted (8 min)

==> Purge soft-deleted resources
    OK  Purged Key Vault kv-ailzdeveus2ai7kq2d

Removal complete.
```

**Must end with** `Removal complete.` Otherwise it ends with `Removal finished with N problem(s) to check:` and the
list. Never deleted: anything your configuration marks as `existing` (your hub, VNets, DNS zones, Log Analytics
workspace); for those only what the landing zone added is removed.

---

## Optional: Azure DevOps pipeline

Only when you deploy with Azure Pipelines. Full guide: [Deploy with Azure Pipelines](11-azure-pipelines.md).

**Command** (`<name>` is your deployment's name):

```powershell
./scripts/optional/Initialize-AzureDevOps.ps1 -Config <name> -OrganizationUrl https://dev.azure.com/<organization> -GitHubRepository <owner>/<repository> -PipelineClientId <app ID> -GitHubToken $gh -GrantAccess
```

Example, for the deployment `contoso`:

```powershell
./scripts/optional/Initialize-AzureDevOps.ps1 -Config contoso -OrganizationUrl https://dev.azure.com/contoso -GitHubRepository contoso/azure-ai-landing-zone -PipelineClientId 00000000-0000-0000-0000-000000000000 -GitHubToken $gh -GrantAccess
```

Expected output (ends with):

```text
==> Pipeline permissions
    OK  ailz-deploy and ailz-teardown may use the service connection, the variable group ailz-contoso and the environments

Azure DevOps is ready: https://dev.azure.com/contoso/ai-landing-zone
```

| Pipeline stage | Runs | Expected |
|---|---|---|
| Validate, Prerequisites, Pre-check | Every `ailz-deploy` run | `Configuration checks passed`, `All N prerequisites are met`, `Pre-check PASSED` |
| Preview | Every run; with *Stop after the preview*, the run ends here | `What-if complete. Nothing was changed.` |
| Shared layers | After approval (`ailz-shared`) | Layers `Succeeded` |
| Each environment | In order; approval except `dev` | `Deployment complete.`; smoke tests `Failed: 0`; agent tests pass |
