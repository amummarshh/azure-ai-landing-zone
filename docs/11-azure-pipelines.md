# 11. Deploy with Azure Pipelines (optional)

Instead of running the scripts one by one on your machine, you fill in a form in Azure DevOps and click **Run**. The
pipeline runs the same scripts, in the same order: prerequisites, pre-check, preview, deploy, smoke tests and, if you
tick them, the agents. It signs in to Azure without a password, waits for your approval before it deploys anything
and before each environment except dev, and keeps every report.

This page assumes you have never used Azure DevOps. Each step says **where** you do it (your browser or PowerShell),
what to click or type, and what you should see. The pictures are simulations: the real pages can look slightly
different, but the names of the buttons and fields are the same.

**Before you start**, you need:

| You need | Why |
|---|---|
| A Windows machine with internet access | You prepare the landing zone file and the setup from it. (Linux and macOS work too; install the same tools with your package manager) |
| A GitHub account | Your private copy of the repository lives there |
| A work account that can sign in to Azure and is **Owner** of the subscriptions the landing zone will use | To give the pipeline access to them |
| The subscription IDs, regions and address ranges you want to use | The landing zone file asks for them ([Configure](02-configure.md) explains every setting) |
| About two hours, plus a few days of waiting if you ask for the free pipeline agents (Step 6) | Microsoft checks each request by hand |

Nothing else: no earlier deployment, no copy of the code, no tools. Every step is below.

**Write these down as you go.** The commands use them between `< >`: replace the whole thing, brackets included.

| In the commands | What it is | Example | You choose it in |
|---|---|---|---|
| `<you>` | The GitHub account or organization that owns your private copy | `contoso` | Step 1 |
| `<repository>` | The name of your private copy | `azure-ai-landing-zone` | Step 1 |
| `<name>` | Your deployment: one landing zone, one folder in `deployments/` | `contoso` | Step 4 |
| `<organization>` | Your Azure DevOps organization | `contoso` | Step 5 |

## Words you'll see

| Word | Meaning |
|---|---|
| **Azure DevOps** | Microsoft's website for building and deploying software. Free for small teams |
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

### The whole process

![The whole process: the first time, an update of the original repository and a change of your settings, each from left to right to Azure; and what each of the three pipelines does](media/pipeline-process.svg)

**Nothing moves by itself.** An update to the original repository stays there until you pull it, and Azure stays as it is
until you run a pipeline.

| What happened | What to do |
|---|---|
| The original repository has an update | `git pull` from it, then `git push` ([Get updates](#get-updates)) |
| The update changes only the guide, a script or a pipeline | Usually nothing more: the next run uses it |
| The update changes the Azure resources (`infra/`) | Also run `ailz-deploy`: first with **Stop after the preview** ticked, then without |
| You changed your `landing-zone.yaml` | Commit it, `git push`, then run `ailz-deploy` ([Change a landing zone](#change-a-landing-zone)) |
| You want to remove an environment or the whole landing zone | Run `ailz-teardown` ([Delete](#delete)) |

**Clone, pull and pull request are three different things:**

| | When | What it does |
|---|---|---|
| `git clone` | Once, the first time (Step 3) | Creates the folder on your machine, from **your private repository** |
| `git pull <original repository>` | Later, when the original has an update you want | Adds the update to the folder you already have, from **the original repository** |
| Pull request | When you work with others | Asks your team to review a change before it reaches `main` ([The three pipelines](#the-three-pipelines)) |

### The exact commands, in order

**The first time** (Steps 1 to 14 below explain each one, and have the commands to copy):

![The first time: the 14 steps from the private copy on GitHub to the deployed landing zone, with the exact command or click of each](media/pipeline-commands-first.svg)

**Later**, each time you change your settings, get updates or delete ([Change a landing zone](#change-a-landing-zone),
[Get updates](#get-updates), [Delete](#delete)):

![Later: changing your settings, getting updates and deleting, with the exact command or click of each step](media/pipeline-commands-later.svg)

### How the parts connect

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

## Part 1. Prepare your machine and your landing zone file

### Step 1. Make a private copy of the repository on GitHub

**Where:** your browser.

1. Sign in to `https://github.com`. No account yet: **Sign up** first.
2. Top right, click **+** › **Import repository**.
3. **The URL for your source repository**: `https://github.com/amummarshh/azure-ai-landing-zone.git`
4. If the page also shows boxes for the source's **username** and **access token or password**: leave them **empty**
   (they are only for a private source). If your browser filled them in, clear them.
5. **Owner**: your account or your company's GitHub organization. **Repository name**: `azure-ai-landing-zone`, or
   another name if you already have one called that.
6. Choose **Private**, then **Begin import**. After a minute: *Your import is complete.*

Why private: the pipeline reads your landing zone file from this repository, and the file describes your network
and names your subscriptions. (A fork can't be made private, which is why this is an import.)

![Importing the repository into a private copy on GitHub](media/pipeline-01-repository.svg)

**You should have:** `https://github.com/<you>/<repository>`, marked **Private**, with the code in it.

| If the import fails | Do this |
|---|---|
| The source can't be found | Copy the whole URL again: it ends in `zone.git` |
| It asks for credentials, or says they are wrong | Clear the username and the access token or password |
| The name is already taken | A failed import can leave an empty repository: delete it, or choose another name |
| Your company blocks imports | Ask your GitHub administrator, or use another GitHub organization you own |

### Step 2. Install the tools on your machine

**Where:** Windows PowerShell. Open it: **Start** menu, type `PowerShell`, open **Windows PowerShell**.

Install PowerShell 7 (the scripts need it):

```powershell
winget install --id Microsoft.PowerShell -e
```

Install Git (to get the code and send your file to GitHub):

```powershell
winget install --id Git.Git -e
```

Install the Azure CLI (to sign in to Azure):

```powershell
winget install --id Microsoft.AzureCLI -e
```

Each one ends with `Successfully installed` (or says it's already installed). **Close the window**, then open
**PowerShell 7**: **Start** menu, type `PowerShell 7`. Use this one from now on. Check the three tools: each command
prints a version number.

```powershell
$PSVersionTable.PSVersion.ToString()
```

```powershell
git --version
```

```powershell
az version --query '"azure-cli"' -o tsv
```

![Installing PowerShell 7, Git and the Azure CLI](media/pipeline-02-tools.svg)

**You should have:** three version numbers: PowerShell 7.4 or later, any Git, Azure CLI 2.75 or later.

### Step 3. Get your private copy on your machine and sign in

**Where:** PowerShell 7. Make a work folder and go into it:

```powershell
mkdir C:\work; cd C:\work
```

Clone your private copy. The first time, a window asks you to sign in to GitHub: sign in.

**Command** (`<you>` and `<repository>` are the owner and the name you chose in Step 1):

```powershell
git clone https://github.com/<you>/<repository>.git
```

Example, for the owner `contoso`:

```powershell
git clone https://github.com/contoso/azure-ai-landing-zone.git
```

Go into it. **Run every later command from this folder.** (This page calls it `C:\work\azure-ai-landing-zone`; yours
has your repository's name.)

**Command** (`<repository>` is your repository's name):

```powershell
cd <repository>
```

Example, for the repository `azure-ai-landing-zone`:

```powershell
cd azure-ai-landing-zone
```

Install what the scripts need (Bicep, an Azure CLI extension, two PowerShell modules). It asks before each one:
answer `y`.

```powershell
./scripts/Initialize-Prerequisites.ps1 -ToolsOnly
```

Sign in to Azure with your work account (a browser opens):

```powershell
az login
```

![Cloning the private copy, installing what the scripts need, signing in](media/pipeline-03-code.svg)

**You should have:** `All 7 tools are ready`, and `az login` showing your account and subscriptions.

### Step 4. Create the deployment folder

**Where:** PowerShell 7, in `C:\work\azure-ai-landing-zone`.

A *deployment* is one landing zone. Its settings live in its own folder, `deployments/<name>/`, which you create
now. `<name>` is a short name you choose for this landing zone, for example `contoso` (lowercase letters, digits,
hyphens). The folder holds:

| File | What it is |
|---|---|
| `landing-zone.yaml` | What to build: the hub, the AI Gateway, the environments (dev, prod), their regions, networks and models |
| `landing-zone.env` | Only with Option B: your IDs and emails, which the `landing-zone.yaml` reads |

Choose one of the two options. Every question and setting is explained in [Configure](02-configure.md).

**Option A: the wizard** asks the questions and writes the file. Press Enter to keep the default shown in brackets.

**Command** (`<name>` is the name you choose for this landing zone):

```powershell
./scripts/New-LandingZoneConfig.ps1 -Name <name>
```

Example, for the deployment `contoso`:

```powershell
./scripts/New-LandingZoneConfig.ps1 -Name contoso
```

![Creating the deployment folder with the wizard](media/pipeline-04a-wizard.svg)

The wizard writes your answers, IDs included, into `deployments/<name>/landing-zone.yaml`: there is no
`landing-zone.env` with this option.

**Option B: a template.** Copy a ready-made file into your new folder, then edit it.

**Command** (`<name>` is the name you choose for this landing zone):

```powershell
./scripts/New-LandingZoneConfig.ps1 -Name <name> -FromTemplate full
```

Example, for the deployment `contoso`:

```powershell
./scripts/New-LandingZoneConfig.ps1 -Name contoso -FromTemplate full
```

Open the `landing-zone.yaml` and change the settings to yours (regions, address ranges, which environments...).
Every setting is explained in the file. Save it.

**Command** (`<name>` is your deployment's name):

```powershell
notepad deployments\<name>\landing-zone.yaml
```

Example, for the deployment `contoso`:

```powershell
notepad deployments\contoso\landing-zone.yaml
```

Find your IDs. Your tenant ID:

```powershell
az account show --query tenantId -o tsv
```

Your subscriptions and their IDs:

```powershell
az account list --query "[].{name:name, id:id}" -o table
```

Your own object ID (it gives you access to the models):

```powershell
az ad signed-in-user show --query id -o tsv
```

Put them in the `landing-zone.env`, between the quotes, and save it:

**Command** (`<name>` is your deployment's name):

```powershell
notepad deployments\<name>\landing-zone.env
```

Example, for the deployment `contoso`:

```powershell
notepad deployments\contoso\landing-zone.env
```

| Value | What to put |
|---|---|
| `AILZ_TENANT_ID` | Your tenant ID |
| `AILZ_HUB_SUBSCRIPTION_ID` | The subscription of the hub (network, firewall) |
| `AILZ_CORP_SUBSCRIPTION_ID` | The subscription of the environments (it can be the same one) |
| `AILZ_OPERATOR_OBJECT_ID` | Your own object ID |
| `AILZ_ALERT_EMAIL` | Who gets the alert emails |
| `AILZ_JUMPBOX_PASSWORD` | A password for the jumpbox VM: 12 characters or more, with upper and lower case, a digit and a symbol |
| The other values | Only if your `landing-zone.yaml` uses them (`${env:...}`); otherwise leave them empty |

![Creating the deployment folder from a template and filling in the IDs](media/pipeline-04b-template.svg)

**Both options:** check the file. It changes nothing in Azure.

**Command** (`<name>` is your deployment's name):

```powershell
./scripts/Test-LandingZoneConfig.ps1 -Config <name> -SkipAzureChecks
```

Example, for the deployment `contoso`:

```powershell
./scripts/Test-LandingZoneConfig.ps1 -Config contoso -SkipAzureChecks
```

**You should have:** `Configuration checks passed (Azure checks skipped).` If it lists errors (lines starting with
`XX`), fix them in the file and run it again. The full check against Azure runs in the pipeline.

## Part 2. Set up Azure DevOps (once)

Already done this once and want another landing zone? See [Add another landing zone](#add-another-landing-zone).

### Step 5. Create an Azure DevOps organization

**Where:** your browser.

First, see which account and directory your Azure subscriptions use. In PowerShell 7:

```powershell
az account show --query "{account:user.name, tenant:tenantId}" -o table
```

Use **that account** in the browser, and keep the tenant ID for the check at the end.

1. Open `https://aex.dev.azure.com/me` and sign in with that account. (`https://dev.azure.com` alone can send you to
   the Azure product page or the Azure portal.) If the browser signs you in with another account, use an InPrivate
   window.
2. The page lists your organizations. Choose:

   | You see | Do this |
   |---|---|
   | No organization | **Create new organization** |
   | Organizations where you are **Owner** | Use one of them, or create a new one |
   | Only organizations where you are **Member** | **Create new organization**: the setup needs an administrator. Many organizations you don't recognize usually means you signed in with the wrong account |

3. For a new one: give it a name (for example your company's name) and a region, then **Continue**.
4. If it asks you to create a project, you can skip it: the setup in Step 9 creates it. If you can't skip it, name it
   exactly `ai-landing-zone` and choose **Private**; the setup uses it.
5. Click the **Azure DevOps** logo (top left) to open the organization's page. Bottom left, **Organization settings** › **Microsoft Entra**. It must say the organization is connected to your
   directory, with the same tenant ID as above. If it isn't: **Connect directory** and choose it.

![Creating the Azure DevOps organization and checking its Microsoft Entra connection](media/pipeline-05-organization.svg)

**You should have:** `https://dev.azure.com/<organization>`, connected to your directory. This full address
opens Azure DevOps directly: bookmark it. `<organization>` is the name Step 9 needs.

### Step 6. Make sure the organization has a machine to run the pipeline

**Where:** your browser.

Each time you click **Run**, Azure DevOps lends you a computer in the cloud that runs the scripts. Microsoft calls one
of these a **Microsoft-hosted parallel job**. "Buying a parallel job" means renting one, month by month. You need at
least one, free or paid:

| | Free | Paid |
|---|---|---|
| Longest one job (the work inside a stage) can run | **60 minutes**, then it's stopped | **6 hours** |
| Good for | The preview (Step 12), and usually a landing zone with one environment | Any deployment, with no risk of being stopped |
| Cost | Nothing | A monthly charge, shown on the Billing page |
| When it's ready | Some organizations have it at once; otherwise a few business days after you ask | At once |

**See what you have:** open `https://dev.azure.com/<organization>/_settings/buildqueue` (**Organization settings** ›
**Parallel jobs**) and look at **Microsoft-hosted** under private projects.

| It shows | Do this |
|---|---|
| Free: 1 | Go on to Step 7. Decide in Step 13 if you want a paid one |
| Paid: 1 or more | Go on to Step 7: nothing else to do |
| 0 and 0 | Ask for the free one or buy a paid one (below). Without any, a run waits forever with *No hosted parallelism has been purchased or granted* |

**Ask for the free one:** fill in the form `https://aka.ms/azpipelines-parallelism-request` (your name, email,
organization name, *Private* project). The answer comes by email.

**Buy a paid one:**

1. Open `https://dev.azure.com/<organization>/_settings/billing` (**Organization settings** › **Billing**).
2. If billing isn't set up yet: **Set up billing**, choose the Azure subscription that pays, **Save**.
3. Find the row **Microsoft-hosted CI/CD** (it can be shortened to **MS Hosted CI/CD**).
4. Under **Paid parallel jobs**, change `0` to `1`.
5. Click **Save** at the bottom of the page.

To stop paying later, set it back to `0` on the same page.

![Checking the parallel jobs, requesting the free grant or buying one](media/pipeline-06-agents.svg)

**You should have:** at least 1 Microsoft-hosted parallel job, free or paid (or your request sent; you can continue
meanwhile).

### Step 7. Create the pipeline's identity

**Where:** PowerShell 7, in `C:\work\azure-ai-landing-zone`. The pipeline needs its own identity in Microsoft Entra
to sign in to Azure (an *app registration* with a *service principal*). Create it; `$app` keeps its ID for Step 9.
**Keep this PowerShell window open until Step 9.**

```powershell
$app = az ad app create --display-name ailz-pipeline --query appId -o tsv; az ad sp create --id $app --query id -o tsv
```

Check it (an ID like `00000000-1111-2222-3333-444444444444`):

```powershell
$app
```

![Creating the pipeline's identity](media/pipeline-07-identity.svg)

If your company doesn't let you create app registrations, ask your Entra administrator for one, and set
`$app = '<its application (client) ID>'`.

### Step 8. Create a GitHub token for the setup

**Where:** your browser, then PowerShell 7. The setup uses it once, to connect Azure DevOps to your repository.

1. On GitHub: your picture (top right) › **Settings** › **Developer settings** (bottom left) › **Personal access
   tokens** › **Tokens (classic)** › **Generate new token** › **Generate new token (classic)**.
2. **Note**: `ailz pipelines`. **Expiration**: 30 days. Tick **repo** and **admin:repo_hook**. **Generate token**.
3. Copy the token (it starts with `ghp_`). GitHub shows it only once.
4. In the same PowerShell window as Step 7, paste it when asked:

```powershell
$gh = Read-Host -AsSecureString 'GitHub token'
```

![Creating a GitHub token and pasting it into PowerShell](media/pipeline-08-token.svg)

### Step 9. Run the setup

**Where:** the same PowerShell window (it has `$app` and `$gh`), in `C:\work\azure-ai-landing-zone`. The setup creates
everything in Azure DevOps (the project, the sign-in to Azure, the approvals, the variable group, the three
pipelines) and, with `-GrantAccess`, gives the pipeline's identity **Owner** on every subscription your landing zone
file names. With Option A (wizard) and a jumpbox, it also asks for a jumpbox password and keeps it as a secret.

The jumpbox password needs 12 characters or more, with upper and lower case, a digit and a symbol. Keep it: you sign in
to the jumpbox with it.

**Command** (`<name>` is your deployment, `<organization>` your Azure DevOps organization, `<you>/<repository>` your private copy on GitHub):

```powershell
./scripts/optional/Initialize-AzureDevOps.ps1 -Config <name> -OrganizationUrl https://dev.azure.com/<organization> -GitHubRepository <you>/<repository> -PipelineClientId $app -GitHubToken $gh -GrantAccess
```

Example, for the deployment `contoso`, the organization `contoso` and the GitHub owner `contoso`:

```powershell
./scripts/optional/Initialize-AzureDevOps.ps1 -Config contoso -OrganizationUrl https://dev.azure.com/contoso -GitHubRepository contoso/azure-ai-landing-zone -PipelineClientId $app -GitHubToken $gh -GrantAccess
```

![Running the setup script](media/pipeline-09-setup.svg)

Expected output (IDs shortened):

```text
==> Deployment contoso
    OK  Workload ctso; environments: dev, prod
==> Project ai-landing-zone
    OK  Project ID 1b2c...
==> Service connection sc-ailz (workload identity federation, no secret)
    OK  Federated credential on the pipeline's app (subject /eid1/c/pub/t/...)
==> The pipeline's access to the subscriptions
    OK  00000000-...-000000000001 : Owner (granted now)
    OK  00000000-...-000000000002 : Owner (granted now)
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

**Must end with** `Azure DevOps is ready`. It's safe to run again: run it again after any error, and whenever you
change the deployment's `landing-zone.env` (it updates the variable group).

| If it stops with | Do this |
|---|---|
| `Cannot bind argument to parameter 'PipelineClientId'` | `$app` is empty (a new window): `$app = az ad app list --display-name ailz-pipeline --query [0].appId -o tsv` |
| `didn't accept your Azure sign-in` | `az login` with the account you used in Step 5 |
| `Azure would refuse this jumpbox password` | Run it again and type a longer password |
| `'api-version' is not recognized` | Your copy has an older version of the script: [get the updates](#get-updates) |

| Option | Use |
|---|---|
| `-GrantAccess` | Give the pipeline Owner where it lacks access (you must be Owner there). Without it, the setup only reports what's missing |
| `-Approver <user@domain>` | Who approves (default: you) |
| `-NoApproval dev, test` | Environments that deploy without approval (default: `dev`) |
| `-PoolSubnetId <subnet ID>` | Run the jobs on a Managed DevOps Pool in your own network instead of Microsoft-hosted agents (the subnet must be delegated to `Microsoft.DevOpsInfrastructure/pools`); then set **Agent pool** to `mdp-ailz` in the run form |

### Step 10. Check what the setup created

**Where:** your browser, `https://dev.azure.com/<organization>/ai-landing-zone`.

| Where to click | You should see |
|---|---|
| **Pipelines** › **Pipelines** | `ailz-deploy`, `ailz-teardown`, `ailz-pull-request` |
| **Pipelines** › **Environments** | `ailz-shared`, one per environment (`dev`, `prod`), `ailz-teardown` |
| **Pipelines** › **Library** | The variable group `ailz-<name>` |

![The pipelines, environments and variable group in Azure DevOps](media/pipeline-10-check.svg)

## Part 3. Put your landing zone file in the repository

### Step 11. Commit the landing-zone.yaml

**Where:** PowerShell 7, in `C:\work\azure-ai-landing-zone`. The pipeline reads the file from GitHub, so it must be
committed there. The `deployments` folder is ignored by Git on purpose (so that a `git pull` never changes your
files): add the file explicitly with `-f`. **Never** add the `landing-zone.env`: its values are in the variable
group.

**Command** (`<name>` is your deployment's name):

```powershell
git add -f deployments/<name>/landing-zone.yaml
```

Example, for the deployment `contoso`:

```powershell
git add -f deployments/contoso/landing-zone.yaml
```

A warning that `CRLF will be replaced by LF` is normal.

The first time, tell Git who you are (it writes this on your commits), with your own name and email:

```powershell
git config --global user.name "Your Name"
```

```powershell
git config --global user.email "you@contoso.com"
```

Commit it.

**Command** (`<name>` is your deployment's name):

```powershell
git commit -m "Landing zone <name>"
```

Example, for the deployment `contoso`:

```powershell
git commit -m "Landing zone contoso"
```

Send it to GitHub:

```powershell
git push
```

![Committing the landing zone file and finding it on GitHub](media/pipeline-11-commit.svg)

**You should have:** on GitHub, `deployments/<name>/landing-zone.yaml`, and no `landing-zone.env`. The repository's
history is now also the backup of the file you need to update or delete this landing zone later.

## Part 4. Run the pipeline

### Step 12. First run: preview only

**Where:** your browser, Azure DevOps › **Pipelines** › **ailz-deploy** › **Run pipeline** (top right). A form
opens:

| Field | What to put |
|---|---|
| Branch/tag | `main` |
| Deployment | Your deployment's name, the folder in `deployments/` (example: `contoso`) |
| Environments to deploy, in order | One per line, each starting with `- `. Delete the ones your file doesn't enable: for a prod-only landing zone, delete `- dev` and keep `- prod` |
| Stop after the preview | **Tick it** for this first run: no landing zone resources are created (Prerequisites only registers missing resource providers, which is free) |
| When a region has no capacity | `Stop and report the alternative` (the other choice saves the region the pre-check found and continues) |
| Run the smoke tests | Ticked |
| Deploy and test the Foundry hosted agent | Only if you want it; needs `features.containerRegistry` |
| Deploy and test the Container App agent | Only if you want it; needs `features.containerRegistry` and `features.containerAppsEnvironment` |
| Azure service connection, Agent pool | Leave `sc-ailz` and `Azure Pipelines` |

Click **Run**. If the run says it needs permission to use a resource, click **View** › **Permit**. The run's page shows one box per stage; they turn green one after the other. Click a box to read
its log. When **Preview** is green, open the **Extensions** tab: the what-if lists what the deploy would create or
change. On a first deployment it lists only about 4 items (the monitoring
layer): that's normal, because the later layers need it to exist before they can be previewed.

![First run with Stop after the preview ticked](media/pipeline-12-preview.svg)

**You should have:** Validate, Prerequisites, Pre-check and Preview green. If one is red, see
[When a stage fails](#when-a-stage-fails).

### Step 13. Deploy and approve

**Free or paid parallel job?** ([Step 6](#step-6-make-sure-the-organization-has-a-machine-to-run-the-pipeline) explains
them.) The free one stops a job after 60 minutes. In our test with one environment no job reached 60 minutes (times
below), so the free one can be enough. Azure can be slower on another day, so buy a paid one if you want no risk. If
a free job is stopped, nothing is lost: what was created stays, and **Rerun failed jobs** on the run's page continues from there.

The deployment creates resources that cost money while they exist, mainly the firewall, Bastion, AI Search and the
jumpbox. [Delete](#delete) removes them when you no longer need them.

**Where:** your browser. **Run pipeline** again with the same values, but **untick Stop after the preview**.

1. After the preview, the run stops before **Shared layers**: *1 approval needs your review*. Click **Review**, read
   the what-if, then **Approve**. Azure DevOps also sends you an email.
2. Shared layers (monitoring, hub, AI Gateway), then **dev**: deploy, smoke tests and the agents you ticked.
3. Before **prod** it stops again for approval: check that dev is green, then **Review** › **Approve**.

How long it takes. Times from one real test: one environment (prod) in East US 2, new hub, without the time spent
waiting for approval. Yours can differ.

| Stage | First deployment | Run again on the same landing zone |
|---|---|---|
| Validate, Prerequisites, Pre-check, Preview | 14 minutes | 13 minutes |
| Shared layers | 20 minutes | 10 minutes |
| prod, deploy | 47 minutes | 5 minutes |
| prod, smoke tests | 3 minutes | 3 minutes |
| prod, hosted agent (optional) | | 23 minutes |
| prod, Container App agent (optional) | | 9 minutes |

Each extra environment adds its own deploy and tests. You can close the browser: the run continues.

![Deploying: approving the shared layers, then prod](media/pipeline-13-deploy.svg)

**You should have:** every stage green.

### Step 14. Find the reports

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

In the smoke test results, **Failed must be 0**. A few *skipped* tests are normal: the embeddings test is switched off
by design, and the two isolation tests need a second environment.

![The artifacts and the test results of a run](media/pipeline-14-results.svg)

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

### The pre-check found no capacity in your region

Not an error in your file: Azure has no room for that service in that region right now. The pre-check looks for the
nearest region that works, tests it, and the log's last lines say which value to set. Example:

```text
XX  Environment prod (AI Search): eastus2: no capacity (InsufficientResourcesAvailable). AI Search in eastus works ...: set environments.prod.data.searchLocation = eastus
```

Only AI Search moves to the other region; everything else stays. To accept it:

1. Open the file and set the value the log names. Here, under `prod` › `data`, change `searchLocation: ""` to
   `searchLocation: eastus`. Save it.

   **Command** (`<name>` is your deployment's name):

   ```powershell
   notepad deployments\<name>\landing-zone.yaml
   ```

   Example, for the deployment `contoso`:

   ```powershell
   notepad deployments\contoso\landing-zone.yaml
   ```

2. Commit it:

   **Command** (`<name>` is your deployment's name):

   ```powershell
   git commit -m "Region with capacity" deployments/<name>/landing-zone.yaml
   ```

   Example, for the deployment `contoso`:

   ```powershell
   git commit -m "Region with capacity" deployments/contoso/landing-zone.yaml
   ```

3. Send it to GitHub:

   ```powershell
   git push
   ```

4. **Run pipeline** again with the same values. Don't use **Rerun failed jobs**: it uses the old file.

If you chose **Use the alternative and continue** in the form, the run uses the other region by itself and shows a
warning with the change. Make the same change in your file, or the next run looks for an alternative again, and a later
delete would look in the wrong region.

## The three pipelines

| Pipeline | Starts | Use it to |
|---|---|---|
| `ailz-deploy` | You click **Run pipeline** | Preview, deploy and test |
| `ailz-teardown` | You click **Run pipeline** | [Delete](#delete) |
| `ailz-pull-request` | By itself, when someone opens a pull request to `main` | Check a change to the code before it reaches `main` |

**What is a pull request?** A question to your team, asked on GitHub: "I changed this file. Can it go into `main`?" `main`
is the version everyone uses and the pipelines normally deploy. You need it only when several people change the files.

Example: Sam wants to allow a new website in the firewall.

| # | Who | What happens |
|---|---|---|
| 1 | Sam | Changes the file on a *branch*: a side copy, so `main` stays as it is |
| 2 | Sam | Opens a pull request on GitHub |
| 3 | `ailz-pull-request` | Starts by itself and checks the files for mistakes |
| 4 | GitHub | Shows a green check or a red cross on the pull request |
| 5 | A teammate | Reads the change and clicks **Merge**: it's now in `main` |
| 6 | Sam or the teammate | Runs `ailz-deploy`: only now Azure changes |

Without pull requests, Sam pushes straight to `main` and nobody checks the change first. That's fine when you work alone.
The name is confusing: a pull request has nothing to do with the `git pull` command.

`ailz-pull-request` deploys nothing and doesn't sign in to Azure. It checks two things, and the pull request on GitHub
shows a green check or a red cross:

| Check | What it catches |
|---|---|
| Every Bicep file builds | A mistake in the infrastructure code |
| Every PowerShell script has valid syntax | A typo that would break a script |

It doesn't check the settings in your `landing-zone.yaml`: the preview does (next section). A red cross doesn't block
the merge unless you add a GitHub rule on `main` that requires the check. If you work alone, you can ignore this
pipeline and push to `main` directly.

## Change a landing zone

| You work | Do this |
|---|---|
| Alone | Change the file, commit and push it to `main` (Step 11). Run `ailz-deploy` with **Stop after the preview** ticked to see what would change, then again without it |
| With others | Change the file on a branch, push it and open a pull request. Run `ailz-deploy` with that branch chosen in **Branch/tag** and **Stop after the preview** ticked. Merge, then run `ailz-deploy` on `main` |

## Add another landing zone

You reuse the Azure DevOps project, the pipelines and the sign-in to Azure. First decide what you need:

| You want | Do this |
|---|---|
| Another environment (for example `test`) with the same hub and AI Gateway | Enable it in the **existing** `landing-zone.yaml`, commit and push it (Step 11). Run the setup of that deployment again (step 4 below): it creates the approval. Then run `ailz-deploy` with that environment listed |
| A separate landing zone (another business unit, region or customer) | A **new deployment**: the steps below |

**Where:** PowerShell 7, in your repository's folder.

**1. Create its folder.** The wizard asks the questions ([Step 4](#step-4-create-the-deployment-folder) explains them).

**Command** (`<name>` is the new deployment's name):

```powershell
./scripts/New-LandingZoneConfig.ps1 -Name <name>
```

Example, for the deployment `fabrikam`:

```powershell
./scripts/New-LandingZoneConfig.ps1 -Name fabrikam
```

These answers must differ from your other landing zones:

| Setting | Why |
|---|---|
| Workload name | The names of the Azure resources are built from it |
| Address ranges | They can't overlap if the networks share a hub or are ever connected |
| Hub | Choose one of the two options below |

| Hub | Good for | Keep in mind |
|---|---|---|
| **Share the first hub** (`existing` in the wizard) | Lower cost: one firewall and one Bastion | Its firewall must allow the new network's traffic ([Pre-check](03-precheck.md)). Don't delete the first landing zone while another one uses its hub |
| **Its own hub** (`new`) | Full separation | A second firewall and Bastion to pay for. In the **same subscription and region** as the first hub, also give it other names (`hub.new.resourceGroup`, `vnetName`, `firewall.name`, `bastion.name`): the default names are already taken, and the pre-check stops the run |

**2. Check the file.**

**Command** (`<name>` is the new deployment's name):

```powershell
./scripts/Test-LandingZoneConfig.ps1 -Config <name> -SkipAzureChecks
```

Example, for the deployment `fabrikam`:

```powershell
./scripts/Test-LandingZoneConfig.ps1 -Config fabrikam -SkipAzureChecks
```

**3. Get the ID of the pipeline's identity again.**

```powershell
$app = az ad app list --display-name ailz-pipeline --query [0].appId -o tsv
```

**4. Run the setup for it.** It adds the variable group `ailz-<name>`, the approvals of new environments and the access
to new subscriptions. No GitHub token: the pipelines already exist.

**Command** (`<name>` is the new deployment's name, the others are the same as in Step 9):

```powershell
./scripts/optional/Initialize-AzureDevOps.ps1 -Config <name> -OrganizationUrl https://dev.azure.com/<organization> -GitHubRepository <you>/<repository> -PipelineClientId $app -GrantAccess
```

Example, for the deployment `fabrikam`:

```powershell
./scripts/optional/Initialize-AzureDevOps.ps1 -Config fabrikam -OrganizationUrl https://dev.azure.com/contoso -GitHubRepository contoso/azure-ai-landing-zone -PipelineClientId $app -GrantAccess
```

**5. Add its file to Git.**

**Command** (`<name>` is the new deployment's name):

```powershell
git add -f deployments/<name>/landing-zone.yaml
```

Example, for the deployment `fabrikam`:

```powershell
git add -f deployments/fabrikam/landing-zone.yaml
```

**6. Commit it.**

**Command** (`<name>` is the new deployment's name):

```powershell
git commit -m "Landing zone <name>"
```

Example, for the deployment `fabrikam`:

```powershell
git commit -m "Landing zone fabrikam"
```

**7. Send it to GitHub.**

```powershell
git push
```

**8. Run `ailz-deploy`** with **Deployment** set to the new name: first the preview (Step 12), then the deployment
(Step 13).

## Get updates

Your private copy doesn't follow the original repository: a plain `git pull` only gets what is in **your** copy. To
bring in fixes and new versions, in PowerShell 7, in your repository's folder:

Get the updates from the original repository. Your files in `deployments/` are kept.

```powershell
git pull --no-rebase --no-edit https://github.com/amummarshh/azure-ai-landing-zone.git main
```

Send them to your private copy (the pipeline reads the code from there):

```powershell
git push
```

**Must end with** `main -> main`. If `git pull` says your local changes would be overwritten, you changed one of the
repository's files: undo that change with `git restore <file>`, or commit it, then pull again.

**If it stops with `CONFLICT` and `Automatic merge failed`:** you committed a change to one of the repository's files (for
example, you copied in a fix by hand), and the original changed the same lines since. Cancel the half-finished update:

```powershell
git merge --abort
```

Pull again, keeping the original's version of those lines:

```powershell
git pull --no-rebase --no-edit -X theirs https://github.com/amummarshh/azure-ai-landing-zone.git main
```

Your files in `deployments/` are kept. Where both sides changed the same lines of another file, your change is replaced: if
you need it, make it again afterwards. Then run `git push`, as above.

## Delete

**Where:** your browser, Azure DevOps › **Pipelines** › **ailz-teardown** › **Run pipeline**. The form starts empty or
with its defaults every time: check every field.

| Field | To delete one environment | To delete the whole landing zone |
|---|---|---|
| Branch/tag, Commit | `main`, leave Commit empty | `main`, leave Commit empty |
| Deployment | The folder's name in `deployments/` (example: `contoso`) | The same |
| **What to delete** | `one environment` | **`everything (all environments and the shared layers)`** |
| The environment to delete | Its name (example: `dev`) | Leave `none` |
| Type the workload name | The `workload` value in its `landing-zone.yaml` (example: `ctso`) | The same |

**One environment** keeps the hub, the firewall, Bastion, the AI Gateway and monitoring, and they **keep costing
money**. Choose **everything** when you no longer need the landing zone.

1. The **Check** stage lists what would be deleted. Nothing is deleted there. Read the list: it must match what you
   want to delete.
2. The **Delete** stage waits for approval (`ailz-teardown`): **Review** › **Approve**. From here it can't be undone.
3. It ends with `Removal complete.` It deletes only what the file created ([Delete](08-delete.md)).

![Deleting with the ailz-teardown pipeline](media/pipeline-15-delete.svg)

**It can take more than an hour.** Deleting the Foundry resource group took 25 minutes in our test, and permanently
removing (*purging*) the Foundry agents account can take 20 minutes or more after that. The log prints the elapsed time
every 2 minutes. Let it finish: cancelling leaves a landing zone half deleted. If it's stopped anyway, run it again with
the same values: it continues with what is left.

| Message | Cause | Do this |
|---|---|---|
| `Variable group was not found or is not authorized for use` (it also appears in `ailz-deploy`) | **Deployment** isn't the exact name of the folder: it has the workload name, a typing error or a space at the end. Or the setup was never run for that deployment | Type the folder's name by hand. If it's right, run the setup for it (Step 9) |
| `The run form says ..., but deployment ... has the workload name ...` | The workload name is wrong | Type the name the message shows |
| `What to delete is 'one environment', but The environment to delete is ...` | You left **What to delete** on its default, or the environment isn't in the file | Choose **everything**, or type one of the environments the message lists |
| `AADSTS700024` | The sign-in to Azure expired during a long job | Run it again with the same values |

Not deleted: your GitHub repository, the Azure DevOps organization and its pipelines, the `ailz-pipeline` identity and
its access to your subscriptions. If you bought a parallel job, set it back to `0` ([Step 6](#step-6-make-sure-the-organization-has-a-machine-to-run-the-pipeline)).

## Limits

| Limit | What to do |
|---|---|
| A new organization may have no machine to run pipelines, and the free one stops a job after 60 minutes | [Step 6](#step-6-make-sure-the-organization-has-a-machine-to-run-the-pipeline) explains both, or use a Managed DevOps Pool in your own network (`-PoolSubnetId`) |
| Interactive scripts don't run in a pipeline | The prompt agent lab and the tests from inside the network (jumpbox) stay manual: [Test and report](05-test-and-report.md#tests-from-inside-the-network-jumpbox), [Agents](10-agents.md) |
| The variable group holds the values of one deployment | One group per deployment (`ailz-<name>`); the setup creates it from that deployment's `landing-zone.env` |

Next: [Monitor](06-monitor.md).
