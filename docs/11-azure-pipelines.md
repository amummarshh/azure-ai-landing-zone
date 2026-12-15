# 11. Deploy with Azure Pipelines (optional)

Instead of running the scripts one by one, commit the deployment's `landing-zone.yaml` and run one pipeline. It
runs the same scripts, in the same order: prerequisites, pre-check, preview, deploy, smoke tests and, if you tick
them, the agents. It signs in to Azure without a password, waits for your approval before the first deployment and
before each environment except dev, and keeps every report with the run.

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

## One-time setup

**Step 1. A private copy of the repository.** The pipeline reads your landing zone files from it, so it must be
private. A fork of a public repository is public: use **Import repository** on GitHub
(`https://github.com/new/import`) with this repository's URL, and choose **Private**.

**Step 2. The pipeline's identity.** An app registration with a service principal:

```powershell
$app = az ad app create --display-name ailz-pipeline --query appId -o tsv; az ad sp create --id $app --query id -o tsv
```

The command prints the service principal's object ID. `$app` keeps the application (client) ID for the next steps.

Give it Owner (or Contributor plus Role Based Access Control Administrator) on every subscription of the landing
zone: the hub, monitoring, AI Gateway and environment subscriptions. Once per subscription:

**Command** (`<subscription ID>` is one of the landing zone's subscriptions):

```powershell
az role assignment create --assignee $app --role Owner --scope /subscriptions/<subscription ID>
```

Example:

```powershell
az role assignment create --assignee $app --role Owner --scope /subscriptions/00000000-0000-0000-0000-000000000000
```

The pipeline also gets access to the models of each environment it deploys: the deploy adds its identity to
`access.runtimePrincipals`, so the smoke tests can call the AI Gateway.

**Step 3. An Azure DevOps organization** connected to your Microsoft Entra tenant: `https://dev.azure.com` ›
**New organization**, then **Organization settings** › **Microsoft Entra** › **Connect directory**. You need to be one
of its administrators.

**Step 4. A GitHub personal access token** (classic, scopes `repo` and `admin:repo_hook`), so the setup can create the
pipelines. Without one, the setup prints how to create them in the portal.

```powershell
$gh = Read-Host -AsSecureString 'GitHub token'
```

**Step 5. The setup.** From your copy of the repository, with the deployment folder you created
([Configure](02-configure.md)), signed in with `az login`:

**Command** (`<name>` is your deployment's name):

```powershell
./scripts/optional/Initialize-AzureDevOps.ps1 -Config <name> -OrganizationUrl https://dev.azure.com/<organization> -GitHubRepository <owner>/<repository> -PipelineClientId $app -GitHubToken $gh
```

Example, for the deployment `contoso`:

```powershell
./scripts/optional/Initialize-AzureDevOps.ps1 -Config contoso -OrganizationUrl https://dev.azure.com/contoso -GitHubRepository contoso/azure-ai-landing-zone -PipelineClientId $app -GitHubToken $gh
```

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

| Option | Use |
|---|---|
| `-Approver <user@domain>` | Who approves (default: you) |
| `-NoApproval dev, test` | Environments that deploy without approval (default: `dev`) |
| `-PoolSubnetId <subnet ID>` | Run the jobs on a Managed DevOps Pool in your network instead of Microsoft-hosted agents (the subnet must be delegated to `Microsoft.DevOpsInfrastructure/pools`); then set **Agent pool** to `mdp-ailz` in the run form |

Run it again whenever you change the deployment's `landing-zone.env` (it updates the variable group) or add a
deployment (it adds that deployment's variable group and environments).

## Each landing zone

**Step 1.** Create the deployment folder as usual ([Configure](02-configure.md)), and run the setup (Step 5 above)
for it.

**Step 2.** Commit its `landing-zone.yaml`. `deployments/` is git-ignored so that a `git pull` never touches your
files; add the file explicitly, never the `landing-zone.env`:

**Command** (`<name>` is your deployment's name):

```powershell
git add -f deployments/<name>/landing-zone.yaml; git commit -m "Landing zone <name>"; git push
```

Example, for the deployment `contoso`:

```powershell
git add -f deployments/contoso/landing-zone.yaml; git commit -m "Landing zone contoso"; git push
```

Your repository's history is now the backup of the file you need to update or delete this landing zone later.

## Run the pipeline

Azure DevOps › **Pipelines** › **ailz-deploy** › **Run pipeline**. The form:

| Field | Default | What it does |
|---|---|---|
| Branch | `main` | Which version of your files to use. Pick a pull request's branch to preview it before merging |
| Deployment | `contoso` | The folder in `deployments/` |
| Environments to deploy | `dev`, `prod` | One per line, in order; each must be enabled in the file. For a prod-only landing zone: `- prod` |
| Stop after the preview | off | Runs up to the what-if; deploys nothing |
| When a region has no capacity | Stop and report | **Use the alternative and continue** saves the region (or size, or capacity) the pre-check found, and the run continues with it |
| Run the smoke tests | on | After each environment |
| Deploy and test the Foundry hosted agent | off | Needs `features.containerRegistry` in the environment |
| Deploy and test the Container App agent | off | Needs `features.containerRegistry` and `features.containerAppsEnvironment` |
| Azure service connection | `sc-ailz` | |
| Agent pool | `Azure Pipelines` | Microsoft-hosted Ubuntu; or your Managed DevOps Pool's name |

## What runs

| # | Stage | Script | Waits for | Must end with |
|---|---|---|---|---|
| 1 | Validate | Bicep build; `Test-LandingZoneConfig.ps1 -SkipAzureChecks` | | `Configuration checks passed (Azure checks skipped).` |
| 2 | Prerequisites | `Initialize-Prerequisites.ps1 -Yes` (registers missing resource providers) | | `All N prerequisites are met` |
| 3 | Pre-check | `Test-LandingZoneConfig.ps1 -NonInteractive` | | `Pre-check PASSED` |
| 4 | Preview | `Deploy-LandingZone.ps1 -WhatIf`; the what-if is on the run's **Extensions** tab | | `What-if complete. Nothing was changed.` |
| 5 | Shared layers | `Deploy-LandingZone.ps1 -Layer monitoring,connectivity,platform` | Approval (`ailz-shared`) | Layers `Succeeded` |
| 6 | Each environment, in order | `Deploy-LandingZone.ps1 -Environment <env> -Layer environments,insights,postdeploy`, then `Invoke-SmokeTest.ps1` and the agents you ticked | Approval, except `dev` | `Deployment complete.`; smoke tests `Failed: 0` |

The next environment starts only when the previous one passed, smoke tests included. Every job starts on a fresh
agent and installs the tools first (about a minute: the `aigateway` Azure CLI extension and the PowerShell modules).

## Results

Each run keeps (run › **Summary** › artifacts, and **Tests** for the smoke tests):

| Artifact | What it is |
|---|---|
| `deployment` | The landing-zone.yaml the deploy used, and the pre-check record |
| `what-if-1` | The preview, as text |
| `smoke-report-<env>-1` | The smoke test report: Markdown, HTML, PDF, JUnit |
| `hosted-agent-<env>-1`, `container-app-agent-<env>-1` | The agent test results |

The number at the end is the attempt: a rerun of the job keeps its own copy.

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

Azure DevOps › **Pipelines** › **ailz-teardown** › **Run pipeline**:

| Field | Use |
|---|---|
| Deployment | The folder in `deployments/` |
| What to delete | `one environment`, or `everything (all environments and the shared layers)` |
| The environment | When deleting one environment |
| Type the workload name | The `workload` value in its `landing-zone.yaml`, as a confirmation: anything else stops the run, and nothing is deleted |

The **Check** stage shows what would be deleted (nothing is deleted there); the **Delete** stage waits for approval
(`ailz-teardown`), then runs `Remove-LandingZone.ps1`. It deletes only what the file created ([Delete](08-delete.md)).

## Limits

| Limit | What to do |
|---|---|
| A new Azure DevOps organization has no Microsoft-hosted parallel job: runs wait with *No hosted parallelism has been purchased or granted* | Request the free grant (`https://aka.ms/azpipelines-parallelism-request`, answered in a few business days), buy one parallel job (**Organization settings** › **Parallel jobs**), or use a Managed DevOps Pool |
| Microsoft-hosted agents stop a job after 60 minutes on the free tier (6 hours on paid parallel jobs) | A first deploy of an environment can take longer: buy one Microsoft-hosted parallel job, or use a Managed DevOps Pool (`-PoolSubnetId`) |
| Interactive scripts don't run in a pipeline | The prompt agent lab and the tests from inside the network (jumpbox) stay manual: [Test and report](05-test-and-report.md#tests-from-inside-the-network-jumpbox), [Agents](10-agents.md) |
| The variable group holds the values of one deployment | One group per deployment (`ailz-<name>`); the setup creates it from that deployment's `landing-zone.env` |

Next: [Monitor](06-monitor.md).
