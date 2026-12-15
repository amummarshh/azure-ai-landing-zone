# 2. Configure

Before you start: the [prerequisites](01-prerequisites.md) are in place, the repository is cloned and you are signed
in.

Each landing zone you deploy is a **deployment**: a folder `deployments/<name>/` that holds everything needed to
update or delete that landing zone. In this guide the deployment is called `contoso`; use your own name (lowercase
letters, digits and hyphens).

`<name>` is your deployment's name, for example `contoso`.

| In `deployments/<name>/` | What it is |
|---|---|
| `landing-zone.yaml` | The landing zone's configuration: hub, AI Gateway, monitoring, every environment |
| `landing-zone.env` | Its IDs and emails, read by the `${env:...}` values in `landing-zone.yaml` (only when the file uses them) |
| `.generated/` | The parameters of each layer, written by every deploy for you to review |

Every script then takes the deployment's name: `-Config contoso`.

**Two names, for two different things:**

`<name>` is your deployment's name, for example `contoso`.

| Name | What it is for | Where you see it | Rules | Example |
|---|---|---|---|---|
| **Deployment name** | The folder on your machine that holds the landing zone's files | `deployments/<name>/`, `-Config <name>` | 2-31 lowercase letters, digits, hyphens | `contoso`, `customer-a-prod` |
| **Workload name** (`workload:` in the file) | The start of every resource name in Azure | `rg-ailz2-prod-eus2-ai`, `aigw-ailz2-eus2` | 2-6 lowercase letters or digits | `ailz2` |

They can differ, for example a descriptive folder `customer-a-prod` for the short workload `custa`. **Simplest: use
the same word for both.** Leave out `-Name` and the wizard offers the workload name as the deployment name.

You create the folder in one of two ways.

## Option A: the wizard

**Command** (`<name>` is your deployment's name):

```powershell
./scripts/New-LandingZoneConfig.ps1 -Name <name>     # you are already signed in (prerequisites)
```

Example, for the deployment `contoso`:

```powershell
./scripts/New-LandingZoneConfig.ps1 -Name contoso     # you are already signed in (prerequisites)
```

Leave out `-Name` and the wizard asks for it after the workload name (default: the workload name). A name that is
already taken is refused at once: an existing deployment is never overwritten.

The wizard asks, in this order (press Enter to accept the default in brackets):

| Section | Questions |
|---|---|
| General | Tenant, workload short name (used in every resource name), deployment name, tags |
| 1. Hub | Do you have a hub? Answer `new` (we deploy one), `existing` (use yours) or `none` (no hub: each environment is self-contained), then the details for that choice |
| 2. AI Gateway | Where should it run? Answer `hub`, `dedicated` or `perEnvironment`, then the details for that choice, and the gateway-wide limits |
| 3. Monitoring | Alert emails, existing Log Analytics workspace (optional), retention |
| 4. Environments | For dev, test and prod: needed? subscription, region, `new` spoke (name, address space) or `existing` spoke (VNet ID, existing subnet IDs or new subnet ranges), Foundry names, model capacity, limits, budget, who gets access, optional features |

It writes `deployments/contoso/landing-zone.yaml`, with your answers (IDs included) in the file: no env file is
needed. Review it before deploying.

![Configure with the wizard](media/configure-wizard.svg)

**Demo:** [Configure with the wizard](videos.md#demo-1-configure-with-the-wizard-about-6-minutes) (recording script; link to the recorded video to be added)

## Option B: start from a template

Use this when you'd rather edit a file than answer questions. Four steps.

**Step 1: pick the template** closest to your scenario. Each is a ready-made configuration file in `config/`:

| Template name (`-FromTemplate`) | File it copies | Start from it when |
|---|---|---|
| `full` | `config/landing-zone.example.yaml` | You want to see every setting, each with a comment |
| `existing-hub` | `config/examples/existing-hub.yaml` | You already have a hub; shared gateway in a new subnet of your hub; dev and prod in new spokes |
| `existing-spoke` | `config/examples/existing-spoke.yaml` | You have a hub **and** an existing VNet the environment must live in (we add only the subnets you ask for) |
| `dedicated-gateway` | `config/examples/dedicated-gateway.yaml` | New hub; the gateway owned separately, in its own VNet and subscription |
| `per-environment-gateway` | `config/examples/per-environment-gateway.yaml` | New hub; a separate gateway in each environment's spoke |

**Step 2: create your deployment folder from it.** The command makes your own copy of the template:

- it creates the folder `deployments/<name>/`;
- it copies the template there as `landing-zone.yaml`;
- it copies `config/landing-zone.env.example` there as `landing-zone.env`, for your IDs.

The templates in `config/` stay unchanged: never edit them, edit your copy.

**Command** (`<name>` is your deployment's name, `<template>` a template name from the table):

```powershell
./scripts/New-LandingZoneConfig.ps1 -Name <name> -FromTemplate <template>
```

Example, for the deployment `contoso`, from the `full` template:

```powershell
./scripts/New-LandingZoneConfig.ps1 -Name contoso -FromTemplate full
```

Expected output:

```
    OK  Created deployments/contoso/ with your own copies of the full template:
    deployments/contoso/landing-zone.yaml   copied from config/landing-zone.example.yaml (the template itself is unchanged)
    deployments/contoso/landing-zone.env    copied from config/landing-zone.env.example
Next:
    1. Edit your configuration (every setting is explained in config/landing-zone.example.yaml):  code deployments/contoso/landing-zone.yaml
    2. Fill in your IDs and emails between the quotes:  code deployments/contoso/landing-zone.env
    3. Prepare Azure:  ./scripts/Initialize-Prerequisites.ps1 -Config contoso
```

**Step 3: edit your copy.** Replace the values with yours (see [Section by section](#section-by-section)).

**Command:**

```powershell
code deployments/<name>/landing-zone.yaml
```

Example, for the deployment `contoso`:

```powershell
code deployments/contoso/landing-zone.yaml
```

**Step 4: fill in your IDs and emails**, between the quotes ([the values](01-prerequisites.md#step-2-your-environment-values-landing-zoneenv)).

**Command:**

```powershell
code deployments/<name>/landing-zone.env
```

Example, for the deployment `contoso`:

```powershell
code deployments/contoso/landing-zone.env
```

Then continue with [Prepare Azure and pre-check](03-precheck.md).

| From the template | From an example |
|---|---|
| ![Configure from the template](media/configure-template.svg) | ![Configure from an example](media/configure-example.svg) |
| **Demo:** [Configure from the template](videos.md#demo-2-configure-from-the-full-template-about-3-minutes) | **Demo:** [Configure from an example](videos.md#demo-3-configure-from-an-example-about-3-minutes) |

## One folder per deployment

You need a landing zone's own configuration to update or delete it: the delete script removes what **that** file
describes. So each deployment keeps its own folder, and nothing can overwrite it by accident:

| Safeguard | What it prevents |
|---|---|
| One folder per deployment, each with its own `landing-zone.env` | Deployment 2's subscription IDs ending up in deployment 1's configuration |
| `deployments/` is git-ignored (only its README is in the repository) | `git pull`, `git reset --hard` or `git checkout .` changing or deleting a configuration; customer IDs being committed |
| `New-LandingZoneConfig.ps1` never overwrites a folder | A second wizard run replacing the first deployment's file |
| Values loaded from one deployment's env file are cleared when a script loads another's, in the same PowerShell window | Running the delete for deployment 1 right after working on deployment 2, with deployment 2's IDs |
| The pre-check refuses a workload name that another deployment already uses in the same subscription | Two configurations deploying and deleting the same resources |
| Scripts run without `-Config` only when there is exactly one deployment; with several they stop and list them | A command acting on a deployment you didn't choose |
| The delete script shows the deployment, its workload and subscriptions, and asks you to **type the workload name** | Deleting the wrong landing zone with a habitual `y` |

A second landing zone is a second folder:

```powershell
./scripts/New-LandingZoneConfig.ps1 -Name fabrikam
./scripts/Test-LandingZoneConfig.ps1 -Config fabrikam
```

Give it its own **workload** name when it uses the same subscriptions: resource names are built from it.

## Back up your deployment folder

`deployments/` is outside Git on purpose, so Git doesn't keep a copy either. After each deploy, the script reminds
you. Keep a copy of `deployments/<name>/` somewhere safe:

`<name>` is your deployment's name, for example `contoso`.

| Where | How |
|---|---|
| A team share (OneDrive, SharePoint, a file share) | Copy the whole folder after each deploy or configuration change |
| A **private** repository of your own (recommended for teams and pipelines) | Commit the configuration: `git add -f deployments/<name>/landing-zone.yaml`. **Never** commit `landing-zone.env`: put its values in your pipeline's variable groups, or in Azure Key Vault |

`git clean -x` deletes ignored files, including `deployments/`. Don't run it in this repository.

If a deployment's folder is lost, don't write a new configuration from memory and delete with it: a different file
deletes different resources. Recreate the file from your backup, or ask the team that deployed it.

## Move an existing configuration

Before deployment folders, every landing zone used `config/landing-zone.yaml` and `config/landing-zone.env`. The
scripts still accept that file (`-Config config/landing-zone.yaml`), but a Git update can overwrite it. Move it into
its own folder:

1. Create the folder and copy both files (use the deployment's name instead of `contoso`):

   **Command** (`<name>` is your deployment's name):

   ```powershell
   New-Item -ItemType Directory deployments/<name>
   Copy-Item config/landing-zone.yaml, config/landing-zone.env deployments/<name>/
   ```

   Example, for the deployment `contoso`:

   ```powershell
   New-Item -ItemType Directory deployments/contoso
   Copy-Item config/landing-zone.yaml, config/landing-zone.env deployments/contoso/
   ```

2. Check it reads the same landing zone (changes nothing):

   **Command** (`<name>` is your deployment's name):

   ```powershell
   ./scripts/Deploy-LandingZone.ps1 -Config <name> -WhatIf
   ```

   Example, for the deployment `contoso`:

   ```powershell
   ./scripts/Deploy-LandingZone.ps1 -Config contoso -WhatIf
   ```

   Expected: the same resource names as before, and `What-if complete. Nothing was changed.`

3. Remove the old copies, so the pre-check doesn't report two configurations for one landing zone:

   ```powershell
   Remove-Item config/landing-zone.yaml, config/landing-zone.env
   ```

If `git pull` stops with `Your local changes to the following files would be overwritten by merge:
config/landing-zone.yaml`, do steps 1 to 3 first, then pull again.

### Autocomplete and error checking in VS Code

`config/landing-zone.schema.json` describes every setting: its type, its allowed values and what it means. VS Code
uses it to help you while you type:

1. Install [VS Code](https://code.visualstudio.com/).
2. Open the **repository folder** (File › Open Folder › `azure-ai-landing-zone`). VS Code proposes the recommended
   extensions; accept **YAML** (Red Hat). The repository's `.vscode/settings.json` already links the schema to
   `deployments/*/landing-zone.yaml`, `config/*.yaml` and `config/examples/*.yaml`.
3. Open `deployments/contoso/landing-zone.yaml` and:
   - press **Ctrl+Space** for suggestions: under `hub:` you get `mode`, `new`, `existing`; after `mode:` you get only
     `new`, `existing`, `none`;
   - **hover** over a setting to read what it means;
   - look for **red underlines**: a typo such as `mode: exsting`, a number where text is expected, or a missing
     required setting. Hover to see what's wrong.

The schema catches typing and structure mistakes in the editor. The [pre-check](03-precheck.md) catches problems the
editor can't know about, such as overlapping address ranges, quota, permissions and VM capacity.
## Rules that apply to every value

`<name>` is your deployment's name, for example `contoso`.

| Rule | Example |
|---|---|
| `auto` (or empty) generates a name `<type>-<workload>-<env>-<region>` | `vnetName: auto` → `vnet-ailz-dev-eus2` |
| `${env:NAME}` reads a value from `deployments/<name>/landing-zone.env`, so IDs stay out of Git ([how to fill it in](01-prerequisites.md#step-2-your-environment-values-landing-zoneenv)) | `subscriptionId: ${env:AILZ_CORP_SUBSCRIPTION_ID}` |
| Secrets are never in the file | The jumpbox password is prompted for (or read from `$env:AILZ_JUMPBOX_PASSWORD`) |
| Globally unique names get a 5-character suffix | `aif-ailz-dev-eus2-models-7kq2d` |

## Section by section

The file has five sections. Each one below lists the **options** you can choose from, **when to choose** each, **what
you enter**, and a **YAML example** you can copy. Replace the example values with yours.

### General

What you enter:

- **`tenantId`**: your Microsoft Entra tenant ID. Find it with `az account show --query tenantId -o tsv`.
- **`workload`**: a short name, 2 to 6 lowercase letters or digits, used in every resource name.
- **`tags`**: tags added to every resource.

```yaml
tenantId: 5e8a1c2d-3b4f-4a6e-9c0d-1f2e3a4b5c6d
workload: ailz                  # resource names become aigw-ailz-eus2, vnet-ailz-dev-eus2, ...
tags:
  costCenter: ai-platform
  owner: ai-platform-team
```

### 1. Hub (connectivity)

**Question: do you already have a hub network?** Choose one option for `hub.mode`.

#### Option 1: `new`, we deploy a hub for you

- **Choose it when** you have no hub yet, or you want a dedicated hub for the AI landing zone.
- **What we deploy:** hub VNet, Azure Firewall with all the landing zone rules, Azure Bastion, the 9 private DNS zones,
  and the AI Gateway subnet (with placement `hub`).
- **What you enter:**
  - `subscriptionId`: the connectivity subscription that will hold the hub.
  - `region`: the region, normally the same as your environments.
  - `addressSpace`: a /22 or larger that doesn't overlap any other network.
  - `firewall.sku`: `Basic` for dev and test, `Standard` or `Premium` for production. The firewall's rules can be
    tuned in the [firewall policy](#firewall-policy-optional) section.
  - `bastion.sku`: `Basic` or `Standard`.
  - Names: leave `auto`, or give your own.

```yaml
hub:
  mode: new
  new:
    subscriptionId: 7f3b2a10-1c2d-4e5f-8a9b-0c1d2e3f4a5b
    region: eastus2
    resourceGroup: auto           # → rg-hub-eus2
    vnetName: auto                # → vnet-hub-eus2
    addressSpace: 10.0.0.0/22
    firewall: { name: auto, sku: Standard }
    bastion:  { name: auto, sku: Basic }
```

#### Option 2: `existing`, use the hub you already have

- **Choose it when** your network team already runs a hub with a firewall and the `privatelink.*` DNS zones.
- **What we deploy:** only what connects to your hub: the spoke peerings, the DNS zone links and, with placement `hub`,
  the AI Gateway subnet in your hub. **We never change your firewall**: it must allow the rules listed in
  [Pre-check](03-precheck.md#existing-hub-firewall-rules).
- **What you enter:**
  - `vnetId`: the hub VNet's resource ID. Find it with `az network vnet show -g <rg> -n <vnet> --query id -o tsv`.
  - `region`: the hub's region.
  - `addressSpace`: the hub's address space, used to check for overlaps.
  - `firewallPrivateIp`: the private IP of your hub firewall (or network virtual appliance).
  - `privateDnsZonesResourceGroupId`: the resource group that holds your `privatelink.*` zones.

```yaml
hub:
  mode: existing
  existing:
    vnetId: /subscriptions/7f3b2a10-1c2d-4e5f-8a9b-0c1d2e3f4a5b/resourceGroups/rg-connectivity/providers/Microsoft.Network/virtualNetworks/vnet-hub-weu
    region: westeurope
    addressSpace: 10.0.0.0/16
    firewallPrivateIp: 10.0.1.4
    privateDnsZonesResourceGroupId: /subscriptions/7f3b2a10-1c2d-4e5f-8a9b-0c1d2e3f4a5b/resourceGroups/rg-private-dns
```

#### Option 3: `none`, no hub at all

- **Choose it when** you don't have a hub and don't want one: a proof of concept, or an isolated environment.
- **What we deploy:** nothing shared. **Each environment's spoke gets its own** Azure Firewall, Bastion and private
  DNS zones, and works on its own.
- **What you enter:** nothing in this section.
- **Limitation:** without a hub there is nothing to share, so the AI Gateway placement must be `perEnvironment`.

```yaml
hub:
  mode: none
```

### 2. AI Gateway

**Question: where should the AI Gateway run?** Choose one option for `aiGateway.placement`. See the diagrams in
[Architecture](00-architecture.md).

#### Option 1: `hub`, one shared gateway in the hub VNet (default)

- **Choose it when** you want one gateway for all environments, managed with the hub. Dev and prod are separated by
  aliases (`chat-dev`, `chat-prod`) and by roles scoped to each alias.
- **Needs** hub `new` or `existing`.
- **What you enter:**
  - `subnetAddressPrefix`: `auto` with a new hub (the 2nd /24 of the hub). With an existing hub, a **free** /24 in your
    hub (a /27 is the minimum).

```yaml
aiGateway:
  placement: hub
  name: auto                      # → aigw-ailz-eus2 (max 24 characters)
  resourceGroup: auto             # → rg-ailz-aigw-eus2
  hub:
    subnetName: snet-aigw
    subnetAddressPrefix: auto     # existing hub example: 10.0.20.0/24
```

#### Option 2: `dedicated`, one shared gateway in its own VNet and subscription

- **Choose it when** an AI platform team should own the gateway separately from the network team.
- **Needs** hub `new` or `existing`. The gateway VNet is peered to the hub.
- **What you enter:**
  - `subscriptionId` and `region` for the gateway.
  - `network.mode: new` with an `addressSpace` (/23), **or** `network.mode: existing` with your `vnetId` and a free
    `subnetAddressPrefix`.

```yaml
aiGateway:
  placement: dedicated
  dedicated:
    subscriptionId: 2c4e6a80-9b1d-4f3e-a5c7-d9e1f3a5b7c9
    region: eastus2
    network:
      mode: new
      vnetName: auto              # → vnet-ailz-aigw-eus2
      addressSpace: 10.5.0.0/23
```

#### Option 3: `perEnvironment`, one gateway in each environment's spoke

- **Choose it when** you want the strongest separation between environments, or you have no hub.
- **Works with** any hub option, and is required with hub `none`.
- **What you enter:** nothing extra. Each spoke's `snet-aigw` hosts its gateway, and aliases are plain `chat` and
  `embeddings`.

```yaml
aiGateway:
  placement: perEnvironment
```

#### For every placement: gateway-wide limits and MCP servers

- **`baseline`**: limits for every caller across every model and MCP server.
- **`mcpServers`**: the MCP servers the gateway federates, with tool allow and block lists.

```yaml
aiGateway:
  baseline:
    tokensPerMinutePerCaller: 50000
    requestsPerMinutePerCaller: 300
    costPerCallerPerDay: "20"     # US dollars, across all models
    contentSafetySeverity: Medium # Low (strictest) | Medium | High
    allowedClientCidrs: []        # gateway IP filter; empty = off
  mcpServers:
    - name: learn
      displayName: Microsoft Learn
      description: Search and fetch official Microsoft documentation.
      namespace: learn
      url: https://learn.microsoft.com/api/mcp
      allowedTools: ["*"]
      blockedTools: ["*code_sample*"]
```

### 3. Monitoring

**Question: do you already have a Log Analytics workspace?**

- **Option 1, create one (default):** leave `existingLogAnalyticsWorkspaceId` empty.
- **Option 2, use yours:** give its resource ID in `existingLogAnalyticsWorkspaceId`.

Also enter **`alertEmails`**, the people who receive alerts and budget notifications. Without at least one address,
**no Azure budgets are created**.

```yaml
monitoring:
  resourceGroup: auto                     # → rg-ailz-monitor-eus2
  existingLogAnalyticsWorkspaceId: ""     # or /subscriptions/.../workspaces/law-central
  retentionInDays: 30
  alertEmails:
    - ai-platform-team@contoso.com
```

#### Firewall policy (optional)

Applies to every firewall the landing zone creates: the new hub's, and each spoke's own firewall with `hub.mode: none`.
An existing hub's firewall is never changed (see [Pre-check](03-precheck.md#existing-hub-firewall-rules)).

- **`firewall.azureServiceTags`:** the Azure service tags the workloads may reach on TCP 443. The default includes
  `AzureCloud`, which is every Azure public IP address, so the FQDN allow-list barely restricts anything hosted in
  Azure. For production, try the stricter list in `config/landing-zone.example.yaml` in dev first, and add back any tag
  the firewall logs show as denied (the Network workbook, or `AZFWNetworkRule` in Log Analytics).
- **`firewall.snatPrivateTraffic`** (`auto` | `true` | `false`, new hub only): the hub firewall translates the source
  address of traffic between two VNets that are only peered to the hub, so the reply finds its way back. `auto` turns it
  on for a dedicated AI Gateway, whose calls to each environment's Foundry private endpoint depend on it. Set `true` if a
  jumpbox must reach another environment's spoke.
- **`firewall.jumpboxInternetAccess`** (default `true`): the jumpbox may browse **any website** on HTTP/HTTPS through
  the firewall, to install tools (Git, editors) and read documentation. It applies to the jumpbox subnets only: the
  workload subnets (agents, apps, AI Gateway) keep the allow-list, and every call is still logged
  (`AZFWApplicationRule`). Set `false` to limit the jumpbox to the allow-listed sites (portals, sign-in, GitHub, PyPI,
  PowerShell Gallery, Windows Update).

```yaml
firewall:
  azureServiceTags: [AzureCloud, AzureActiveDirectory, AzureFrontDoor.FirstParty]
  snatPrivateTraffic: auto
  jumpboxInternetAccess: true
```

### 4. Environments

**Question: which environments do you need?** Each of `dev`, `test` and `prod` is either on (`enabled: true`) or off
(`enabled: false`). Several environments can share one subscription.

For each enabled environment, answer the following.

#### Where it runs

- **`subscriptionId`**: the landing zone subscription for this environment.
- **`region`**: for example `eastus2`.

#### The spoke network: choose one option for `spoke.mode`

**Option 1: `new`, we create the spoke VNet**

- **Choose it when** the environment gets a fresh network.
- **What you enter:** one `addressSpace` of /21 that overlaps nothing. All subnets are carved from it (see
  [Architecture](00-architecture.md#network-layout)).

```yaml
    spoke:
      mode: new
      resourceGroup: auto         # → rg-ailz-dev-eus2-network
      vnetName: auto              # → vnet-ailz-dev-eus2
      addressSpace: 10.10.0.0/21  # prod example: 10.11.0.0/21
```

**Option 2: `existing`, use your VNet**

- **Choose it when** the environment must live in a VNet you already have.
- **What we change in your VNet:** only the subnets you ask us to create, and, if you choose, the peering and DNS links.
- **What you enter:**
  - `vnetId` and its `addressSpace`.
  - For each subnet, **either** the `id` of an existing subnet **or** an `addressPrefix` for a new one:
    - `agent`: /24 recommended, delegated to `Microsoft.App/environments` (we delegate it if we create it).
    - `privateEndpoints`: /26 or larger.
    - `jumpbox`: only if `features.jumpbox` is on.
    - `gateway`: only with placement `perEnvironment`.
  - `peerToHub`: `true` if we should create the peering to the hub, `false` if it is already peered.
  - `linkPrivateDnsZones`: `true` to link the hub's `privatelink.*` zones to your VNet.

```yaml
    spoke:
      mode: existing
      existing:
        vnetId: /subscriptions/4a6c8e00-2b3d-4f5a-9c1e-3d5f7a9b1c3e/resourceGroups/rg-app-network/providers/Microsoft.Network/virtualNetworks/vnet-app-dev
        addressSpace: 10.20.0.0/20
        peerToHub: false
        linkPrivateDnsZones: true
        subnets:
          agent:            { addressPrefix: 10.20.8.0/24 }   # we create it
          privateEndpoints: { id: /subscriptions/.../virtualNetworks/vnet-app-dev/subnets/snet-endpoints }   # yours
```

#### Foundry and models

- **`modelsAccountName`** and **`agentsAccountName`**: `auto`, or your own names (globally unique, 2 to 64 characters).
- **`projectName`**: the Foundry project where app teams build agents.
- **`models`**: three deployments, and optionally more chat models in `additional`. `capacity` is in thousands of
  tokens per minute and must fit your quota (the pre-check counts every deployment).

```yaml
    foundry:
      modelsAccountName: auto     # → aif-ailz-dev-eus2-models-xxxxx
      agentsAccountName: auto     # → aif-ailz-dev-eus2-ai-agents-xxxxx
      projectName: agents
      models:
        primary:    { deploymentName: gpt-5-mini,             modelName: gpt-5-mini,             modelVersion: "2025-08-07", skuName: GlobalStandard,   capacity: 50 }
        failover:   { deploymentName: gpt-5-mini-dz,          modelName: gpt-5-mini,             modelVersion: "2025-08-07", skuName: DataZoneStandard, capacity: 50 }
        embeddings: { deploymentName: text-embedding-3-large, modelName: text-embedding-3-large, modelVersion: "1",          skuName: GlobalStandard,   capacity: 50 }
        additional:               # optional: more chat models, for automatic model selection (below)
          - { deploymentName: gpt-5-nano, modelName: gpt-5-nano, modelVersion: "2025-08-07", skuName: GlobalStandard, capacity: 50 }
          - { deploymentName: gpt-5,      modelName: gpt-5,      modelVersion: "2025-08-07", skuName: GlobalStandard, capacity: 20 }
```

#### Automatic model selection: the `chat-auto` alias (optional, AI Gateway preview)

With `features.autoModelSelection: true`, the environment gets a second chat alias, **`chat-auto-<env>`**, next to the
unchanged `chat-<env>`. For each prompt, Foundry's **model router** ranks the alias's models and the gateway sends
the prompt to the best fit: easy prompts to a small model, hard ones to a stronger one. Apps choose it simply by
calling `chat-auto-<env>` instead of `chat-<env>`.

| Setting | Values | Default |
|---|---|---|
| `features.autoModelSelection` | `true`, `false` | `false` |
| `autoModelSelection.objective` | `Balanced` (quality and cost), `Quality`, `Cost` (case-sensitive) | `Balanced` |
| `autoModelSelection.precedence` | `modelFirst` (best model across all priorities), `prioritiesFirst` (only the highest-priority backends) | `modelFirst` |
| `foundry.models.additional` | More chat models; together with the primary they're what model router chooses from | none |

```yaml
    foundry:
      models:
        primary:  { deploymentName: gpt-5-mini, ... }     # unchanged: also in chat-auto
        failover: { deploymentName: gpt-5-mini-dz, ... }  # unchanged: chat-<env>'s backup only
        additional:
          - { deploymentName: gpt-5-nano, modelName: gpt-5-nano, modelVersion: "2025-08-07", skuName: GlobalStandard, capacity: 50 }
          - { deploymentName: gpt-5,      modelName: gpt-5,      modelVersion: "2025-08-07", skuName: GlobalStandard, capacity: 20 }
    features:
      autoModelSelection: true
    autoModelSelection:
      objective: Balanced
      precedence: modelFirst
```

`chat-auto-<env>` gets the same daily token and cost limits as `chat-<env>`, the same content filter (it's on every
deployment), and the same role assignments (your runtime principals, the agents
project, the workload identity). The Foundry project's gateway connection offers it to prompt agents too.

**Which model answered?** Every response names it (`"model": "gpt-5-nano-2025-08-07"`, and the gateway header
`x-ms-served-model`). The smoke test and the agent tests show it, and the dashboard tile *AI Gateway: model that
answered, per alias* counts it.

**Before you turn it on:**

- **Preview.** Automatic model selection is a preview feature of the AI Gateway: no SLA, not recommended for
  production yet. That's why `chat-<env>` stays as it is; apps opt in by changing the alias name.
- **Model router's pool.** Every model must be in model router's pool
  ([list](https://learn.microsoft.com/azure/foundry/openai/concepts/model-router-models)); the pre-check warns
  otherwise. `gpt-5-nano`, `gpt-5-mini` and `gpt-5` (2025-08-07) are, and all support Chat Completions and Responses.
- **Parameters aren't adapted.** A parameter that the chosen model doesn't support (for example a non-default
  `temperature`) returns an error.
- **Stricter requests.** Model router rejects some requests that `chat-<env>` accepts, with `400
  ModelRouterInputUnsupported` ("The request payload is not supported by automatic model selection"). Seen with tool
  calls: an assistant message that calls a tool must carry `"content": null`. This repository's agents send it; your
  own apps may need the same.
- **No failover.** In the preview the gateway accepts failover settings on an automatic-selection alias when it's
  created, but refuses every later update with them ("Failover budgets are supported only for Backend Pools"). So
  `chat-auto-<env>` has none: on a 429 the caller gets the 429. `chat-<env>` keeps its failover.
- **Follow-up turns stay put.** A Responses call with `previous_response_id` goes to the model that answered the
  first turn; model router doesn't rank it again.
- **Cost.** Model router charges no routing fee during the preview; you pay the chosen model's usage. Pay-as-you-go
  deployments cost nothing while idle.

The wizard asks for it (default no) and, when you say yes, adds `gpt-5-nano` and `gpt-5` and asks for the objective.

#### Data services

- **`searchSku`**: `basic` (dev, test) or `standard` (production).
- **`searchLocation`**: AI Search region. Leave empty for the environment's region.
- **`cosmosLocation`**: Cosmos DB region. Leave empty for the environment's region.
- **`alternativeRegions`**: regions the pre-check may offer, in order, when AI Search or Cosmos DB has no capacity in
  its region. Leave empty for the regions nearest the environment's.

You rarely set the two locations by hand: the pre-check tests AI Search capacity and Cosmos DB access, and when the
region has none it offers the next region and, once you confirm, writes it here (see
[the pre-check](03-precheck.md#when-something-has-no-capacity)). Only these data services can live in another region:
the Foundry account, the jumpbox and the spoke stay in the environment's region. Their private endpoints stay in the
spoke, so traffic stays private. A region can't change after the service is created.

```yaml
    data:
      searchSku: basic
      searchLocation: ""                       # set by the pre-check when you confirm another region
      cosmosLocation: ""
      alternativeRegions: [eastus, centralus]  # optional; empty = nearest regions
```

#### Limits and budget

All limits are **per caller** (each user, group member, app or agent project counts separately).

```yaml
    governance:
      tokensPerMinutePerCaller: 20000
      tokensPerDayPerCaller: 1000000
      costPerCallerPerDay: "5"    # US dollars on the chat alias
      monthlyBudget: 1500         # Azure budget for this environment (needs monitoring.alertEmails)
      contentSafetySeverity: Medium
```

#### Who gets access

**`runtimePrincipals`**: the users or groups that may call this environment's models and MCP tools, and build agents in
its Foundry project. Prefer groups. Find an object ID with `az ad group show -g <name> --query id -o tsv` or
`az ad user show --id <upn> --query id -o tsv`.

```yaml
    access:
      runtimePrincipals:
        - { objectId: 9b2d4f60-1a3c-4e5b-8d7f-0a2c4e6b8d0f, type: Group }   # app team
        - { objectId: 3c5e7a90-2b4d-4f6a-9e8c-1b3d5f7a9c1e, type: User }    # platform engineer
```

#### Optional features: turn each one on or off

- **`jumpbox`**: a Windows VM in the spoke, reached through Bastion, to use private resources and the Foundry portal.
- **`gatewayConnection`**: connects the Foundry project to the gateway, so prompt agents use gateway models.
- **`modelsProject`**: a Foundry project on the **models** resource too (named `foundry.modelsProjectName`, default
  `models`), for the Foundry portal's playground, evaluations and fine-tuning against the model deployments. The
  people in `access.runtimePrincipals` get *Foundry User* on the models resource. Calls made there go to the models
  directly, **not through the AI Gateway** (no gateway limits or gateway telemetry; the content filter still applies).
  Off by default; the wizard asks.
- **`testAliases`** (default `true`, every environment): three aliases with tiny limits (`test-token-limit`,
  `test-cost-limit`, `test-failover`) that the smoke tests use to prove the gateway returns 429, 403 and fails over.
  They're a test tool: your real aliases' limits are untouched, and nobody's app uses them. Set `false` to leave them out.
- **`containerRegistry`**: a private Container Registry for workload images.
- **`containerAppsEnvironment`**: a private Container Apps environment for workloads.
- **`keyVaultPurgeProtection`** (default `false`): Key Vault purge protection. **Off**, deleting the landing zone
  removes the Key Vault completely (the delete script purges it), so you can redeploy with the same names right away.
  **On**, Azure keeps a deleted vault and its secrets recoverable for 7 days, and nobody can purge it earlier: its
  name stays taken for those 7 days. Azure doesn't allow turning purge protection off again on an existing vault.
- **`autoModelSelection`**: the `chat-auto-<env>` alias, where model router picks the model per prompt (AI Gateway
  preview). See [Automatic model selection](#automatic-model-selection-the-chat-auto-alias-optional-ai-gateway-preview).

```yaml
    features:
      jumpbox: true
      gatewayConnection: true
      modelsProject: false        # true: a project on the models resource too
      testAliases: true           # default; the smoke tests' governance checks
      containerRegistry: false
      containerAppsEnvironment: false
      autoModelSelection: false   # true: the chat-auto-<env> alias (preview)
      keyVaultPurgeProtection: false  # true: a deleted Key Vault is kept 7 days and can't be purged
    jumpbox:
      adminUsername: azureadmin   # the password is asked for at deployment
      vmSize: Standard_D2as_v6
```

#### Turning an environment off

```yaml
  test:
    enabled: false
```

Next: [Prepare Azure and pre-check](03-precheck.md).
