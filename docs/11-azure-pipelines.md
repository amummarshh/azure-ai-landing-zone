# 11. Deploy with Azure Pipelines (optional)

Instead of running the scripts one by one on your machine, you fill in a form in Azure DevOps and click **Run**. The
pipeline runs the same scripts, in the same order: prerequisites, pre-check, preview, deploy, smoke tests and, if you
tick them, the agents. It signs in to Azure without a password, waits for your approval before it deploys anything
and before each environment except dev, and keeps every report.

This page assumes you have never used Azure DevOps. Each step says **where** you do it (your browser or PowerShell),
what to click or type, and what you should see. The pictures are simulations: the real pages can look slightly
different, but the names of the buttons and fields are the same.

**Before you start:** you have done [Prerequisites](01-prerequisites.md) and [Configure](02-configure.md): you have
a copy of this repository on your machine and a deployment folder, `deployments/<name>/`, with its
`landing-zone.yaml` and `landing-zone.env`. You also need:

| You need | Why |
|---|---|
| A GitHub account | Your private copy of the repository lives there |
| A work account that can sign in to Azure and is **Owner** of the landing zone's subscriptions | To give the pipeline access to them |
| About one hour, plus a few days of waiting if you ask for the free pipeline agents (Step 4) | |

## Words you'll see

| Word | Meaning |
|---|---|
| **Azure DevOps** | Microsoft's website for building and deploying software, at `https://dev.azure.com`. Free for small teams |
| **Organization, project** | Your company's space in Azure DevOps, and a folder in it. The setup creates the project `ai-landing-zone` |
| **Pipeline** | A list of steps that runs on a machine in the cloud: here, our scripts |
| **Run** | One execution of a pipeline. You start it with **Run pipeline** and a form |
| **Stage** | A group of steps shown as a box on the run's page: Validate, Pre-check, Preview, dev, prod... |
| **Agent** | The machine that runs a stage. Microsoft provides them (Microsoft-hosted) |
| **Service connection** | How a pipeline signs in to Azure. Here, without any password |
| **Variable group** | Values the pipeline reads; here the same values as your `landing-zone.env` |
| **Environment, approval** | A named target such as `prod`. A pipeline that deploys to it stops and waits until someone clicks **Approve** |
| **Artifact** | A file a run keeps, such as the smoke test report |


## How it works

```mermaid
flowchart LR
  subgraph People
    D["Deployer"]
    A["Approver"]
  end
  subgraph GitHub["GitHub: your private repository"]
    R["deployments/#lt;name#gt;/landing-zone.yaml<br/>pipelines/, scripts/, infra/"]
  end
  subgraph ADO["Azure DevOps"]
    P["Pipeline ailz-deploy<br/>(run form)"]
    G["Variable group ailz-#lt;name#gt;<br/>(the .env values)"]
    E["Environments<br/>approvals"]
    J["Agent<br/>(Microsoft-hosted Ubuntu)"]
    O["Run results<br/>what-if, reports"]
  end
  subgraph Entra["Microsoft Entra ID"]
    I["Pipeline app registration<br/>federated credential"]
  end
  subgraph Azure["Azure subscriptions"]
    Z["Hub, monitoring, AI Gateway,<br/>dev and prod spokes"]
  end
  D -- "1 commits the YAML" --> R
  D -- "2 Run pipeline" --> P
  R -- "checkout" --> J
  P --> J
  G --> J
  J -- "3 token, no secret" --> I
  J -- "4 runs the scripts" --> Z
  E -- "5 waits for" --> A
  J -- "6 keeps" --> O
```

| Part | What it holds |
|---|---|
| Your private GitHub repository | This code and `deployments/<name>/landing-zone.yaml`, committed. Never the `landing-zone.env` |
| Variable group `ailz-<name>` | The values of `deployments/<name>/landing-zone.env`; the jumpbox password as a secret |
| Service connection `sc-ailz` | How the pipeline signs in: the app registration, through a federated credential (no secret) |
| Environments | `ailz-shared` (before the first deployment), one per landing zone environment, `ailz-teardown`. All but `dev` need approval |
| Pipelines | `ailz-deploy` (deploy and test), `ailz-teardown` (delete), `ailz-pull-request` (checks every pull request) |

## Part 1. One-time setup

Do this once. For a second landing zone later, only Step 7 is repeated.

### Step 1. Make a private copy of the repository on GitHub

**Where:** your browser.

1. Sign in to `https://github.com`.
2. Top right, click **+** › **Import repository**.
3. **The URL for your source repository**: `https://github.com/amummarshh/azure-ai-landing-zone.git`
4. **Owner**: your account or your company's GitHub organization. **Repository name**: `azure-ai-landing-zone`.
5. Choose **Private**, then **Begin import**. After a minute: *Your import is complete.*

Why private: the pipeline reads your landing zone file from this repository, and the file describes your network.
(A fork can't be made private, which is why this is an import.)

![Importing the repository into a private copy on GitHub](media/pipeline-01-repository.svg)

**You should have:** `https://github.com/<you>/azure-ai-landing-zone`, marked **Private**.

### Step 2. Get your private copy on your machine

**Where:** PowerShell, in the folder where you keep your projects. Clone your private copy into a new folder:

**Command** (`<you>` is the owner you chose in Step 1):

```powershell
git clone https://github.com/<you>/azure-ai-landing-zone.git ailz-pipeline
```

Example, for the owner `contoso`:

```powershell
git clone https://github.com/contoso/azure-ai-landing-zone.git ailz-pipeline
```

Go into it:

```powershell
cd ailz-pipeline
```

Copy in the deployment folder you created with the wizard in your first copy of the repository:

**Command** (`<first copy>` is the folder of the copy you've used so far, `<name>` your deployment's name):

```powershell
Copy-Item -Recurse <first copy>\deployments\<name> deployments\
```

Example, for the first copy in `..\azure-ai-landing-zone` and the deployment `contoso`:

```powershell
Copy-Item -Recurse ..\azure-ai-landing-zone\deployments\contoso deployments\
```

From now on, work in this folder (`ailz-pipeline`).

![Cloning the private copy and copying in the deployment folder](media/pipeline-02-clone.svg)

**You should have:** `deployments\<name>\landing-zone.yaml` and `landing-zone.env` in `ailz-pipeline`.

### Step 3. Create an Azure DevOps organization

**Where:** your browser.

1. Open `https://dev.azure.com` and sign in with your **work account**, the one you use for Azure.
2. If it asks, create an organization: give it a name (for example your company's name) and a region, then
   **Continue**. If you already have one, use it.
3. It offers to create a project: **skip it**. The setup in Step 7 creates the project.
4. Bottom left, **Organization settings** › **Microsoft Entra**. It must say the organization is connected to your
   company's directory (the one your Azure subscriptions belong to). If it isn't: **Connect directory** and choose it.

![Creating the Azure DevOps organization and checking its Microsoft Entra connection](media/pipeline-03-organization.svg)

**You should have:** `https://dev.azure.com/<organization>`, connected to your directory. Note the organization's
name: Step 7 needs it.

### Step 4. Make sure the organization can run pipelines

**Where:** your browser. A new organization usually has **no** Microsoft-hosted agent yet, and a run would wait
forever with *No hosted parallelism has been purchased or granted*.

1. **Organization settings** › **Parallel jobs**. Look at **Microsoft-hosted** for private projects.
2. If it shows 0, choose one:

| Option | How | When it's ready |
|---|---|---|
| **Free** | Fill in the form `https://aka.ms/azpipelines-parallelism-request` (your name, email, organization name, *Private* project) | A few business days, by email. Free jobs stop after 60 minutes, which a first deploy of an environment can exceed |
| **Paid** (recommended to deploy) | **Organization settings** › **Billing** › set up billing with an Azure subscription, then **Microsoft-hosted CI/CD** › **Paid parallel jobs** › `1` › **Save** | At once. Jobs can run up to 6 hours |

![Checking the parallel jobs, requesting the free grant or buying one](media/pipeline-04-agents.svg)

**You should have:** at least 1 Microsoft-hosted parallel job (or your request sent; you can continue meanwhile).

### Step 5. Create the pipeline's identity and give it access

**Where:** PowerShell, in `ailz-pipeline`. The pipeline needs its own identity in Microsoft Entra, with access to
your subscriptions. Sign in:

```powershell
az login
```

Create the identity (an *app registration* with a *service principal*). `$app` keeps its ID for Step 7; keep this
PowerShell window open until then:

```powershell
$app = az ad app create --display-name ailz-pipeline --query appId -o tsv; az ad sp create --id $app --query id -o tsv
```

Give it **Owner** on every subscription your `landing-zone.env` lists (the landing zone creates role assignments,
which needs Owner). This reads the subscription IDs from the file and prints `Owner` once per subscription:

**Command** (`<name>` is your deployment's name):

```powershell
Get-Content deployments/<name>/landing-zone.env | ForEach-Object { if ($_ -match '^AILZ_\w*SUBSCRIPTION_ID\s*=\s*"?([0-9a-fA-F-]{36})') { $Matches[1] } } | Sort-Object -Unique | ForEach-Object { az role assignment create --assignee $app --role Owner --scope "/subscriptions/$_" --query roleDefinitionName -o tsv }
```

Example, for the deployment `contoso`:

```powershell
Get-Content deployments/contoso/landing-zone.env | ForEach-Object { if ($_ -match '^AILZ_\w*SUBSCRIPTION_ID\s*=\s*"?([0-9a-fA-F-]{36})') { $Matches[1] } } | Sort-Object -Unique | ForEach-Object { az role assignment create --assignee $app --role Owner --scope "/subscriptions/$_" --query roleDefinitionName -o tsv }
```

If it says it can't find the service principal, wait a minute (a new identity takes a moment to appear everywhere)
and run it again. If your `landing-zone.yaml` writes a subscription ID directly instead of `${env:...}`, give that
one access too: `az role assignment create --assignee $app --role Owner --scope /subscriptions/<subscription ID>`.

![Creating the pipeline's identity and giving it Owner on the subscriptions](media/pipeline-05-identity.svg)

**You should have:** one `Owner` line per subscription. Step 7 checks it again.

### Step 6. Create a GitHub token for the setup

**Where:** your browser, then PowerShell. The setup uses it once, to connect Azure DevOps to your repository.

1. On GitHub: your picture (top right) › **Settings** › **Developer settings** (bottom left) › **Personal access
   tokens** › **Tokens (classic)** › **Generate new token** › **Generate new token (classic)**.
2. **Note**: `ailz pipelines`. **Expiration**: 30 days. Tick **repo** and **admin:repo_hook**. **Generate token**.
3. Copy the token (it starts with `ghp_`). GitHub shows it only once.
4. In the same PowerShell window as Step 5, paste it when asked:

```powershell
$gh = Read-Host -AsSecureString 'GitHub token'
```

![Creating a GitHub token and pasting it into PowerShell](media/pipeline-06-token.svg)

### Step 7. Run the setup

**Where:** the same PowerShell window (it has `$app` and `$gh`), in `ailz-pipeline`. The setup creates everything in
Azure DevOps: the project, the sign-in to Azure, the approvals, the variable group with your `landing-zone.env`
values, and the three pipelines.

**Command** (`<name>` is your deployment's name, `<organization>` your Azure DevOps organization, `<you>` your GitHub owner):

```powershell
./scripts/optional/Initialize-AzureDevOps.ps1 -Config <name> -OrganizationUrl https://dev.azure.com/<organization> -GitHubRepository <you>/azure-ai-landing-zone -PipelineClientId $app -GitHubToken $gh
```

Example, for the deployment `contoso`, the organization `contoso` and the GitHub owner `contoso`:

```powershell
./scripts/optional/Initialize-AzureDevOps.ps1 -Config contoso -OrganizationUrl https://dev.azure.com/contoso -GitHubRepository contoso/azure-ai-landing-zone -PipelineClientId $app -GitHubToken $gh
```

![Running the setup script](media/pipeline-07-setup.svg)

Expected output (IDs shortened):

```text
==> Deployment contoso
    OK  Workload ctso; environments: dev, prod
==> Project ai-landing-zone
    OK  Project ID 1b2c...
==> Service connection sc-ailz (workload identity federation, no secret)
    OK  Federated credential on the pipeline's app (subject sc://contoso/ai-landing-zone/sc-ailz)
==> The pipeline's access to the subscriptions
    OK  00000000-... : Owner
==> Environments and approvals
    OK  ailz-shared (approval by you@contoso.com)
    OK  dev (no approval)
    OK  prod (approval by you@contoso.com)
    OK  ailz-teardown (approval by you@contoso.com)
==> Variable group ailz-contoso
    OK  8 values (AILZ_JUMPBOX_PASSWORD is secret)
==> Pipelines
    OK  ailz-deploy (id 12): pipelines/azure-pipelines.yml
    OK  ailz-teardown (id 13): pipelines/teardown.yml
    OK  ailz-pull-request (id 14): pipelines/pull-request.yml
==> Pipeline permissions
    OK  ailz-deploy and ailz-teardown may use the service connection, the variable group ailz-contoso and the environments

Azure DevOps is ready: https://dev.azure.com/contoso/ai-landing-zone
```

**Must end with** `Azure DevOps is ready`. If a line says the pipeline can't deploy to a subscription, do Step 5 for
it and run the setup again (it's safe to run any number of times).

| Option | Use |
|---|---|
| `-Approver <user@domain>` | Who approves (default: you) |
| `-NoApproval dev, test` | Environments that deploy without approval (default: `dev`) |
| `-PoolSubnetId <subnet ID>` | Run the jobs on a Managed DevOps Pool in your own network instead of Microsoft-hosted agents (the subnet must be delegated to `Microsoft.DevOpsInfrastructure/pools`); then set **Agent pool** to `mdp-ailz` in the run form |

Run the setup again whenever you change the deployment's `landing-zone.env` (it updates the variable group) or add a
deployment folder (it adds that deployment's variable group and environments).

### Step 8. Check what the setup created

**Where:** your browser, `https://dev.azure.com/<organization>/ai-landing-zone`.

| Where to click | You should see |
|---|---|
| **Pipelines** › **Pipelines** | `ailz-deploy`, `ailz-teardown`, `ailz-pull-request` |
| **Pipelines** › **Environments** | `ailz-shared`, one per environment (`dev`, `prod`), `ailz-teardown` |
| **Pipelines** › **Library** | The variable group `ailz-<name>` |

![The pipelines, environments and variable group in Azure DevOps](media/pipeline-08-check.svg)

## Part 2. Put your landing zone file in the repository

### Step 9. Commit the landing-zone.yaml

**Where:** PowerShell, in `ailz-pipeline`. The pipeline reads the file from GitHub, so it must be committed there.
The `deployments` folder is ignored by Git on purpose (so that a `git pull` never changes your files): add the file
explicitly with `-f`. **Never** add the `landing-zone.env`: its values are in the variable group.

**Command** (`<name>` is your deployment's name):

```powershell
git add -f deployments/<name>/landing-zone.yaml
```

Example, for the deployment `contoso`:

```powershell
git add -f deployments/contoso/landing-zone.yaml
```

Commit it:

**Command** (`<name>` is your deployment's name):

```powershell
git commit -m "Landing zone <name>"
```

Example:

```powershell
git commit -m "Landing zone contoso"
```

Push it to GitHub:

```powershell
git push
```

![Committing the landing zone file and finding it on GitHub](media/pipeline-09-commit.svg)

**You should have:** on GitHub, `deployments/<name>/landing-zone.yaml`, and no `landing-zone.env`. The repository's
history is now also the backup of the file you need to update or delete this landing zone later.

## Part 3. Run the pipeline

### Step 10. First run: preview only

**Where:** your browser, Azure DevOps › **Pipelines** › **ailz-deploy** › **Run pipeline** (top right). A form
opens:

| Field | What to put |
|---|---|
| Branch/tag | `main` |
| Deployment | Your deployment's name, the folder in `deployments/` (example: `contoso`) |
| Environments to deploy, in order | One per line, each starting with `- `. Only environments your file enables. For a prod-only landing zone: `- prod` |
| Stop after the preview | **Tick it** for this first run: nothing is deployed |
| When a region has no capacity | `Stop and report the alternative` (the other choice saves the region the pre-check found and continues) |
| Run the smoke tests | Ticked |
| Deploy and test the Foundry hosted agent | Only if you want it; needs `features.containerRegistry` |
| Deploy and test the Container App agent | Only if you want it; needs `features.containerRegistry` and `features.containerAppsEnvironment` |
| Azure service connection, Agent pool | Leave `sc-ailz` and `Azure Pipelines` |

Click **Run**. The run's page shows one box per stage; they turn green one after the other. Click a box to read
its log. When **Preview** is green, open the **Extensions** tab: the what-if lists what the deploy would create or
change. On a first deployment it stops after the first layer, because the later layers need it to exist.

![First run with Stop after the preview ticked](media/pipeline-10-preview.svg)

**You should have:** Validate, Prerequisites, Pre-check and Preview green. If one is red, see
[When a stage fails](#when-a-stage-fails).

### Step 11. Deploy and approve

**Where:** your browser. **Run pipeline** again with the same values, but **untick Stop after the preview**.

1. After the preview, the run stops before **Shared layers**: *1 approval needs your review*. Click **Review**, read
   the what-if, then **Approve**. Azure DevOps also sends you an email.
2. Shared layers (monitoring, hub, AI Gateway), then **dev**: deploy, smoke tests and the agents you ticked.
3. Before **prod** it stops again for approval: check that dev is green, then **Review** › **Approve**.

A first deployment takes a few hours in total; you can close the browser, the run continues.

![Deploying: approving the shared layers, then prod](media/pipeline-11-deploy.svg)

**You should have:** every stage green.

### Step 12. Find the reports

**Where:** the run's page.

| Tab | What it has |
|---|---|
| **Summary** › **Related: published** | The artifacts: click one to download it as a zip |
| **Tests** | Every smoke test, passed or failed, per environment |
| **Extensions** | The what-if of the preview |

| Artifact | What it is |
|---|---|
| `deployment` | The landing-zone.yaml the deploy used, and the record that the pre-check passed |
| `what-if-1` | The preview, as text |
| `smoke-report-<env>-1` | The smoke test report: Markdown, HTML, PDF, JUnit |
| `hosted-agent-<env>-1`, `container-app-agent-<env>-1` | The agent test results |

The number at the end is the attempt: a rerun of a job keeps its own copy.

![The artifacts and the test results of a run](media/pipeline-12-results.svg)

## What each stage runs

| # | Stage | Script | Waits for | Must end with |
|---|---|---|---|---|
| 1 | Validate | Bicep build; `Test-LandingZoneConfig.ps1 -SkipAzureChecks` | | `Configuration checks passed (Azure checks skipped).` |
| 2 | Prerequisites | `Initialize-Prerequisites.ps1 -Yes` (registers missing resource providers) | | `All N prerequisites are met` |
| 3 | Pre-check | `Test-LandingZoneConfig.ps1 -NonInteractive` | | `Pre-check PASSED` |
| 4 | Preview | `Deploy-LandingZone.ps1 -WhatIf` | | `What-if complete. Nothing was changed.` |
| 5 | Shared layers | `Deploy-LandingZone.ps1 -Layer monitoring,connectivity,platform` | Approval (`ailz-shared`) | Layers `Succeeded` |
| 6 | Each environment, in order | `Deploy-LandingZone.ps1 -Environment <env> -Layer environments,insights,postdeploy`, then `Invoke-SmokeTest.ps1` and the agents you ticked | Approval, except `dev` | `Deployment complete.`; smoke tests `Failed: 0` |

The next environment starts only when the previous one passed, smoke tests included. Every job starts on a fresh
agent and installs the tools first (about a minute).

## When a stage fails

Open the failed step and read its last lines: the scripts say what failed and how to fix it (`Fix:`). Fix it, then
choose one:

| What you fixed | Then |
|---|---|
| Something outside the file: a role, a quota request, a policy exception | **Rerun failed jobs** on the same run |
| The landing-zone.yaml (commit and push it) | **Run pipeline** again: a rerun uses the files of the original run |

Rerunning is safe: layers already deployed are checked and kept, and the run continues where it failed.

**The pre-check found an alternative.** With **Stop and report**, the run fails and the log says which value to set,
for example `set aiSearch.region = centralus`. Set it in the file, commit, run again. With **Use the alternative and
continue**, the run uses it and shows a warning with the change: commit the same change, or the next run finds it
again (and a later delete would look in the wrong region).

## Change a landing zone

Change the file on a branch and open a pull request: `ailz-pull-request` checks that everything still builds. To see
what would change on Azure, run `ailz-deploy` on that branch with **Stop after the preview** ticked. Merge, then run
`ailz-deploy` on `main`.

## Delete

**Where:** your browser, Azure DevOps › **Pipelines** › **ailz-teardown** › **Run pipeline**:

| Field | Use |
|---|---|
| Deployment | The folder in `deployments/` |
| What to delete | `one environment`, or `everything (all environments and the shared layers)` |
| The environment | When deleting one environment |
| Type the workload name | The `workload` value in its `landing-zone.yaml`, as a confirmation: anything else stops the run, and nothing is deleted |

The **Check** stage shows what would be deleted (nothing is deleted there); the **Delete** stage waits for approval
(`ailz-teardown`), then runs `Remove-LandingZone.ps1`. It deletes only what the file created ([Delete](08-delete.md)).

![Deleting with the ailz-teardown pipeline](media/pipeline-13-delete.svg)

## Limits

| Limit | What to do |
|---|---|
| A new Azure DevOps organization has no Microsoft-hosted parallel job: runs wait with *No hosted parallelism has been purchased or granted* | Request the free grant (`https://aka.ms/azpipelines-parallelism-request`, answered in a few business days), buy one parallel job (**Organization settings** › **Parallel jobs**), or use a Managed DevOps Pool |
| Microsoft-hosted agents stop a job after 60 minutes on the free tier (6 hours on paid parallel jobs) | A first deploy of an environment can take longer: buy one Microsoft-hosted parallel job, or use a Managed DevOps Pool (`-PoolSubnetId`) |
| Interactive scripts don't run in a pipeline | The prompt agent lab and the tests from inside the network (jumpbox) stay manual: [Test and report](05-test-and-report.md#tests-from-inside-the-network-jumpbox), [Agents](10-agents.md) |
| The variable group holds the values of one deployment | One group per deployment (`ailz-<name>`); the setup creates it from that deployment's `landing-zone.env` |

Next: [Monitor](06-monitor.md).
