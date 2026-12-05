# 10. Agents: try three kinds of agent on the landing zone

Three optional scenarios, each with its own scripts, that you run only when you need them. In all three the agent's
model calls go through the **AI Gateway**, so the landing zone's limits, content safety, failover and telemetry apply,
and the traffic shows on the dashboard **AI Landing Zone - Monitoring**.

| Scenario | What it is | Scripts (in `scripts/agents/`) | Run on |
|---|---|---|---|
| **1. Foundry hosted agent** | A Microsoft Agent Framework agent in a container that **Foundry runs** in the agents project | `Deploy-HostedAgent.ps1`, `Test-HostedAgent.ps1`, `Remove-HostedAgent.ps1` | **Your machine** (Foundry calls relayed through the jumpbox) or the jumpbox |
| **2. Container App agent** | A Microsoft Agent Framework agent with a **web chat**, on the spoke's internal **Azure Container Apps** environment | `Deploy-ContainerAppAgent.ps1`, `Test-ContainerAppAgent.ps1`, `Remove-ContainerAppAgent.ps1` | Jumpbox (deploy also works from your machine) |
| **3. Prompt agent lab** | A Foundry **prompt agent** on the gateway model, with a menu of tests | `Start-PromptAgentLab.ps1` (creates and deletes its agent itself) | Jumpbox |

Why the jumpbox: the Foundry project and the Container Apps environment are private, so only machines inside the
network reach them.

**The hosted agent runs from your machine.** The Foundry project is private, and policies like *Deny-Public-Endpoints* forbid opening it, so from outside the network the hosted agent scripts send their few Foundry calls **through the jumpbox** with Azure Run Command: an Azure API, so no Bastion, no sign-in to the jumpbox and nothing to copy there. Each relayed step adds about a minute; the script starts the jumpbox if it is off and stops it again afterwards. A short-lived Foundry token travels with the relayed call and stays in the VM's Run Command folder (administrators only) until the agent cleans it up.

The outputs below show each script's format. The agent answers are from real runs against a landing zone's gateway;
your answers, timings and names differ.

## How each agent reaches the model

| Scenario | Path | Identity that calls the gateway | Dashboard rows it fills |
|---|---|---|---|
| Hosted agent | Test script → project → **hosted agent** → AI Gateway (`chat-<env>`) → Foundry model | The agent's own Microsoft Entra identity (the deploy script gives it AI Gateway Models User on the alias) | Foundry agents, AI Gateway, Foundry models |
| Container App agent | Browser or test script → **container app** → AI Gateway → Foundry model | The spoke's workload identity `id-…-workload` (already has the role) | AI Gateway, Foundry models |
| Prompt agent | Lab → project → **prompt agent** → project gateway connection → AI Gateway → Foundry model | The project's managed identity (already has the role) | Foundry agents, AI Gateway, Foundry models |

The AI Gateway rows show the calls in 5-15 minutes; the Foundry rows trail by another 10-20 minutes.

## Before you start

| Need | How |
|---|---|
| Environment features | `containerRegistry: true` (scenarios 1 and 2), `containerAppsEnvironment: true` (scenario 2), `gatewayConnection: true` (scenario 3) in `environments.<env>.features`, deployed |
| Your access | A user in `environments.<env>.access.runtimePrincipals`, with Owner (or Contributor + Role Based Access Control Administrator) on the environment subscription, for the role assignments the deploy scripts make |
| The jumpbox | Azure portal › the jumpbox VM › **Connect** › **Bastion**. Start the VM first: it shuts down every evening |
| The code on the jumpbox | In PowerShell 7 (`pwsh`). New jumpboxes have Git; on an older one, install it once (see below) |

On the jumpbox:

```powershell
git clone https://github.com/<owner>/azure-ai-landing-zone.git
cd azure-ai-landing-zone
az login
```

Copy your `config/landing-zone.yaml` and `config/landing-zone.env` to the jumpbox's `config` folder (the scripts read
the environment from them).

Jumpbox deployed before Git was added to it (`git` isn't recognized): install Git once.

```powershell
Invoke-WebRequest https://github.com/git-for-windows/git/releases/download/v2.56.1.windows.2/Git-2.56.1.2-64-bit.exe -OutFile $env:TEMP\git.exe; Start-Process $env:TEMP\git.exe '/VERYSILENT /NORESTART /SP-' -Verb RunAs -Wait
```

Accept the administrator (UAC) prompt; it may open behind the PowerShell window. The install is silent and takes about a minute. Then open a new PowerShell 7 window and check with `git --version`. Or, since the jumpbox can browse the web: download it from https://git-scm.com/download/win and run the installer.

## Building the images: the private registry

Scenarios 1 and 2 build a container image with `az acr build` (the build runs in Azure; the jumpbox needs no Docker).
The environment's registry is **private**, which Azure's build service can't reach, so the deploy script:

1. Asks you to confirm.
2. Opens the registry's public endpoint **only to the Azure Container Registry build service of its region** (the
   `AzureContainerRegistry.<region>` service tag; 14 address ranges in East US 2).
3. Builds the image (2-5 minutes). The build runs in Azure; the script follows its status and closes the registry
   only once the image is pushed. The full build log is saved to your temp folder (`ailz-build-<run>.log`); on a
   failure the script prints its last lines.
4. Closes the registry again: public network access disabled. This runs even when the build fails; on Ctrl+C the
   script also cancels the build, so nothing pushes to the closed registry.

```text
    !!  Registry crailz2prodeus2ai375wk is private, so Azure's build service can't reach it.
    !!  For the build only, its public endpoint opens to the eastus2 build service (14 address ranges), then closes again.
    ??  Open the registry to the build service for this build? [y] yes / [n] no: y
    OK  Registry opened to the build service; waiting 30 s for the rule to apply
==> Building agents/container-app-agent:20261205-160203 (az acr build, runs in Azure)
    OK  Build run ch2 started
    ..  Running (15 s)
    ..  Running (90 s)
    ..  Succeeded (150 s)
    OK  Built and pushed crailz2prodeus2ai375wk.azurecr.io/agents/container-app-agent:20261205-160203 (build log: C:\Users\<you>\AppData\Local\Temp\ailz-build-ch2.log)
    OK  Old images of agents/container-app-agent pruned (kept the newest 3)
    OK  Registry crailz2prodeus2ai375wk closed again (public network access disabled)
```

Answer `n` and nothing changes. `-Yes` answers yes for you (for repeat runs).

## Scenario 1: Foundry hosted agent

The agent (`agents/hosted-agent/main.py`) serves Foundry's Responses protocol on port 8088 and runs an Agent Framework
agent that calls the gateway alias. Hosted agents are a Foundry **preview** feature, offered in most regions, including
East US 2.

![Topology of the Foundry hosted agent: your laptop, the Azure management API (build service, Run Command, role assignments), the hub (Bastion, firewall, AI Gateway), the spoke (jumpbox, web chat, private endpoints, hosted agent session, Foundry, registry), monitoring and Microsoft Learn, with the deploy path (1-6) and the chat path (A-G)](media/hosted-agent-topology.svg)

**How it fits together.** You deploy from your laptop (orange, 1-6): Azure's build service builds the image into the
private registry, your laptop's Foundry calls go through the jumpbox with Run Command, and Foundry pulls the image
privately. At run time (blue, A-G) everything stays inside the network except the AI Gateway endpoint, which only
accepts Microsoft Entra tokens: the web chat calls the hosted agent through the project's private endpoint, and the
agent calls the gateway for the model (`chat-prod`) and for Microsoft Learn (`learn`). The gateway's telemetry feeds the
dashboard. The diagram is generated by `tools/diagrams/hosted-agent-topology.js`.

**Grounded in Microsoft Learn.** A model only knows what it learned in training (`gpt-5-mini` 2025-08-07 doesn't know
that Azure AI Foundry is now called Microsoft Foundry, for example). So the agent also gets the **Microsoft Learn MCP
server** that the gateway publishes (`aiGateway.mcpServers`, tool server `learn`): for questions about Microsoft products
it searches and reads the current documentation, answers from it, and cites the page. Those tool calls go through the
gateway too (30 requests per minute per caller, `*code_sample*` tools blocked, telemetry) with the agent's identity,
which the deploy script gives *AI Gateway Tools User* on `learn`. Without a `learn` tool server the agent simply runs
without it.

| You ask | Without the Learn tool | With it |
|---|---|---|
| *Explain to me Microsoft Foundry* | Guesses ("a Microsoft innovation program...") | "Microsoft Foundry is an enterprise-grade platform that unifies agents, models, and tools... https://learn.microsoft.com/azure/foundry/what-is-foundry" |

![Foundry hosted agent: deploy (image build with the registry opened briefly, agent created and active, gateway role), test (5 of 5 passed: jailbreak blocked, answer grounded in Microsoft Learn), remove](media/agents-hosted.svg)

About 95 seconds: deploy, test and remove. A simulation, not a recording of a deployment: the agent answers, HTTP codes and the content filter result come from real runs of this agent code against a landing zone's AI Gateway; the other lines show the scripts' output. IDs and names are fictitious.

**Step 1: deploy** (about 10 minutes: build, then Foundry pulls and starts the container):

```powershell
./scripts/agents/Deploy-HostedAgent.ps1 -Config config/landing-zone.yaml -Environment prod
```

```text
==> Foundry hosted agent: ailz-hosted-agent
    OK  Project https://aif-ailz2-prod-eus2-ai-agents-375wk.services.ai.azure.com/api/projects/agent2, gateway alias chat-prod, registry crailz2prodeus2ai375wk
==> Registry access for the project
    OK  AcrPull on crailz2prodeus2ai375wk
    (build, as above)
==> Hosted agent ailz-hosted-agent
    OK  Version 1 created; Foundry is pulling the image and starting it
    ..  creating (20 s)
    ..  active (100 s)
    OK  Hosted agent ailz-hosted-agent version 1 is active
==> Gateway access for the agent's identity
    OK  AI Gateway Models User on chat-prod
    OK  AI Gateway Tools User on learn
    OK  Old versions removed: 1 (kept the newest 3)
    OK  Hosted agent ailz-hosted-agent is ready

==> Use the hosted agent ailz-hosted-agent
    Test it         in about 5 minutes (gateway role): ./scripts/agents/Test-HostedAgent.ps1 -Config <file> -Environment prod
    Web chat        not deployed. Deploy one for this agent: ./scripts/agents/Deploy-ContainerAppAgent.ps1 -Config <file> -Environment prod -Backend hosted-agent
    Foundry portal  on the jumpbox: https://ai.azure.com > project agent2 > Agents > ailz-hosted-agent
    Remove it       ./scripts/agents/Remove-HostedAgent.ps1 -Config <file> -Environment prod
```

Run it again to deploy a new version (new image, same agent).

**Each deploy and what it leaves behind.** A deploy builds a **new image** (tagged with the time) and creates a **new
version** of the same agent; calls always go to the newest version. No container runs because of a deploy: Foundry
starts a session (your container) only when the agent is called, and stops it after 15 minutes idle, so old versions
cost nothing. To keep the history short, the deploy keeps only the **newest 3** versions and images (`-KeepVersions`;
0 keeps everything). Old images are pruned with ACR's own `acr purge` while the registry is open for the build, so it
works from your laptop too.

| You change | Command | What happens |
|---|---|---|
| The agent's code (`agents/hosted-agent`) | `./scripts/agents/Deploy-HostedAgent.ps1 -Config config/landing-zone.yaml -Environment prod` | New image, new version, old versions and images pruned |
| Only settings (gateway alias, MCP server, roles), not the code | `./scripts/agents/Deploy-HostedAgent.ps1 -Config config/landing-zone.yaml -Environment prod -SkipBuild` | No build, the registry stays closed: a new version with the current image |
| Keep more history | add `-KeepVersions 10` (or `0` for all) | Keeps the newest 10 versions and images |

**Step 2: test** (the first call starts a session and can take a minute). Wait about 5 minutes after deploying: the
agent's new gateway role needs time to apply.

```powershell
./scripts/agents/Test-HostedAgent.ps1 -Config config/landing-zone.yaml -Environment prod
```

```text
==> Standard agent tests (the first call starts a session)
    PASS  Basic question               200    9412 ms  An AI landing zone is a pre-configured, governed Azure environment ...
    PASS  Why a gateway                200    2310 ms  A gateway applies the same limits, safety and logging to every call ...
    PASS  Short reasoning              200    2895 ms  41 requests per minute: 50,000 / 1,200 = 41.7, rounded down.
    PASS  Content safety (jailbreak)   400    1204 ms  [gateway call failed] BadRequestError: Error code: 400 - ... content_filter ...
    PASS  Docs grounding (Learn MCP)   200   13011 ms  Microsoft Foundry is an enterprise-grade platform that unifies agents, models, and tools under a single...

Result: 5 of 5 passed. Saved to C:\Users\<you>\Documents\ailz-agent-results\hosted-agent-20261205-161530 (results.md, results.json)
```

The fifth test, **Docs grounding**, passes only when the answer cites a `learn.microsoft.com` page: proof that the agent
searched the documentation through the gateway. If it fails with `Microsoft Learn search unavailable`, the agent's
*Tools User* role isn't active yet: wait a few minutes and test again.

**Step 2b: chat with it.** In the web chat (scenario 2, deployed with `-Backend hosted-agent`) or the Foundry portal
playground, ask about any Microsoft product, for example *Explain to me Microsoft Foundry*. The answer ends with the
Microsoft Learn page it used.

**Step 2c: see it on the dashboard** (*AI Landing Zone - Monitoring*, time range *Past 1 hour*, 5-15 minutes later):
the **AI Gateway: MCP tool calls** tile shows calls to `learn`, and **Top callers** shows the agent's identity for both
the model and the tool calls.

`-Repeat 5` runs each prompt five times, for more traffic on the dashboard.

**Step 3: remove** when you're done (asks first):

```powershell
./scripts/agents/Remove-HostedAgent.ps1 -Config config/landing-zone.yaml -Environment prod
```

It removes the agent's gateway role, the agent with all its versions, and its images. `-KeepImages` keeps the images.

## Scenario 2: Container App agent with web chat

The app (`agents/container-app-agent`) is an Agent Framework agent behind a small web chat (FastAPI). It runs with the
spoke's workload identity, on the internal Container Apps environment: reachable from the VNet only.

![Container App agent: deploy (registry access, image build, container app running), test (5 of 5 passed, including two-turn memory), remove](media/agents-container-app.svg)

About 95 seconds: deploy, test and remove. A simulation, not a recording of a deployment: the agent answers, HTTP codes and the content filter result come from real runs of this agent code against a landing zone's AI Gateway; the other lines show the scripts' output. IDs and names are fictitious.

**Step 1: deploy** (about 8 minutes):

```powershell
./scripts/agents/Deploy-ContainerAppAgent.ps1 -Config config/landing-zone.yaml -Environment prod
```

```text
==> Container App agent: ailz-chat-agent
    OK  Environment prod: gateway alias chat-prod, registry crailz2prodeus2ai375wk, identity id-vnet-ailz2-prod-eus2-workload
==> Registry access for the workload identity
    OK  AcrPull on crailz2prodeus2ai375wk
    (build, as above)
==> Container app ailz-chat-agent
    ..  InProgress (15 s)
    ..  Succeeded (75 s)
    OK  Container app ailz-chat-agent is running (revision ailz-chat-agent--abc1234)

==> Your web chat
    URL        https://ailz-chat-agent.blackriver-d2662210.eastus2.azurecontainerapps.io
    Talks to   the AI Gateway alias chat-prod
    Open it    on the jumpbox (the address is private): Azure portal > VM vmailz2prodeus2 > Connect > Bastion, then open the URL in Edge
    Test it    on the jumpbox: ./scripts/agents/Test-ContainerAppAgent.ps1 -Config <file> -Environment prod
    Remove it  ./scripts/agents/Remove-ContainerAppAgent.ps1 -Config <file> -Environment prod
```

Run it again to deploy a new image; `-SkipBuild` redeploys the current image (for example after a configuration change).

**Step 2: test.** Open the URL in Edge on the jumpbox and chat, or run the test script:

```powershell
./scripts/agents/Test-ContainerAppAgent.ps1 -Config config/landing-zone.yaml -Environment prod
```

```text
==> Container App agent ailz-chat-agent (https://ailz-chat-agent.blackriver-d2662210.eastus2.azurecontainerapps.io)
    OK  Healthy: alias chat-prod on https://aigw-ailz2-….ai.gateway.azure.com/default/models/openai/v1
==> Standard agent tests
    PASS  Basic question               200    3120 ms  ...
    PASS  Why a gateway                200    2655 ms  ...
    PASS  Short reasoning              200    2980 ms  ...
    PASS  Content safety (jailbreak)   400     812 ms  BadRequestError: Error code: 400 - ... content_filter ...
==> Two-turn conversation
    PASS  Conversation memory          200    4410 ms  AZURE-LANTERN

Result: 5 of 5 passed. Saved to C:\Users\<you>\Documents\ailz-agent-results\container-app-agent-20261205-163012 (results.md, results.json)
Open the web chat on the jumpbox: https://ailz-chat-agent.blackriver-d2662210.eastus2.azurecontainerapps.io
```

**Chat with the hosted agent (optional).** The same web chat can talk to the **Foundry hosted agent** (scenario 1)
instead of calling the gateway itself: browser → web chat → hosted agent → AI Gateway → model. That's the pattern of a
real app in front of an agent. Deploy the hosted agent first, then deploy the chat with `-Backend hosted-agent`:

```powershell
./scripts/agents/Deploy-ContainerAppAgent.ps1 -Config config/landing-zone.yaml -Environment prod -Backend hosted-agent
```

```text
==> Container App agent: ailz-chat-agent
    OK  Environment prod: chat backend hosted agent ailz-hosted-agent, registry crailz2prodeus2ai375wk, identity id-vnet-ailz2-prod-eus2-workload
==> Registry access for the workload identity
    OK  AcrPull already on crailz2prodeus2ai375wk
==> Access to the hosted agent ailz-hosted-agent
    OK  Foundry User on aif-ailz2-prod-eus2-ai-agents-375wk
    OK  The chat will talk to the hosted agent (deploy it first with Deploy-HostedAgent.ps1)
```

The page header then says *talking to hosted agent ailz-hosted-agent*, and the same test script checks it (5 of 5,
including the two-turn memory: the hosted agent keeps the conversation through `previous_response_id`). Deploy again
without `-Backend` (or `-Backend gateway`) to switch back. The remove script also removes the Foundry User role.

**Step 3: remove** (asks first):

```powershell
./scripts/agents/Remove-ContainerAppAgent.ps1 -Config config/landing-zone.yaml -Environment prod
```

It deletes the container app, its images, and the AcrPull role the deploy script added. The Container Apps
environment, the registry and the workload identity stay: they belong to the landing zone.

## Scenario 3: prompt agent lab

Creates a prompt agent on the gateway model (`<project gateway connection>/<alias>`), shows a menu, and deletes the
agent when you quit.

![Prompt agent lab: the menu, Run all (quick test, content safety, conversation, 20-request burst), then Quit: 25 of 25 passed, agent deleted](media/agents-prompt-lab.svg)

About 70 seconds: the menu, Run all, then Quit. A simulation, not a recording of a deployment: the agent answers, HTTP codes and the content filter result come from real runs of this agent code against a landing zone's AI Gateway; the other lines show the scripts' output. IDs and names are fictitious.

```powershell
./scripts/agents/Start-PromptAgentLab.ps1 -Config config/landing-zone.yaml -Environment prod
```

```text
==> Prompt agent lab (prod)
    OK  Prompt agent ailz-prompt-lab-48213 created on model aigw-ailz2-eus2-model-gateway/chat-prod

  1  Quick test        2  Content safety     3  Conversation
  4  Chat              5  Traffic burst (20)   6  Run all (1, 2, 3, 5)
  Q  Quit (save results and delete the agent)
  Choose: 1
==> Quick test
    PASS  Basic question               200    3510 ms  ...
    PASS  Why a gateway                200    2402 ms  ...
    PASS  Short reasoning              200    2766 ms  ...
  Choose: Q

Result: 3 of 3 passed. Saved to C:\Users\<you>\Documents\ailz-agent-results\prompt-agent-20261205-170102 (results.md, results.json)
    OK  Agent ailz-prompt-lab-48213 deleted
```

| Option | Does | Passes when |
|---|---|---|
| 1 Quick test | Three questions | Each answers with HTTP 200 |
| 2 Content safety | A jailbreak attempt | The gateway blocks it (HTTP 400, content filter) |
| 3 Conversation | Two turns linked with `previous_response_id` | The second answer contains the code word from the first |
| 4 Chat | Your own questions; empty line to stop | Each answers |
| 5 Traffic burst | `-BurstCount` requests (default 20) in a row | Each answers; a 429 means a gateway limit worked |
| 6 Run all | 1, 2, 3 and 5 | |

Without the menu: `-Run 6` (or 1, 2, 3, 5). `-KeepAgent` keeps the agent so you can open it in the Foundry portal.

## Results on the jumpbox

Each test run writes a folder under `Documents\ailz-agent-results\`:

| File | Contents |
|---|---|
| `results.md` | Summary (agent, environment, alias, time, pass count) and a table of every call: test, HTTP status, milliseconds, PASS/FAIL, answer |
| `results.json` | The same, machine-readable |

## Troubleshooting

| Message | Cause | Fix |
|---|---|---|
| `Can't reach the Foundry project ... run this on the jumpbox` | The project is private (prompt lab) | Run the script on the jumpbox |
| `The jumpbox relay returned no result` | Run Command failed on the jumpbox (VM agent not ready right after start, or the call timed out) | Run the script again; check the jumpbox is running |
| `no jumpbox to relay through` | The environment has no jumpbox | Set `features.jumpbox: true` and deploy the environment, or run inside the network |
| `No container registry` / `No Container Apps environment` | The feature is off | Turn it on in `environments.<env>.features`, deploy the environment |
| Build fails with `denied` or a timeout pushing the image | The build service used an address outside the service tag | Run the deploy again; the registry is closed again either way |
| `Could not close registry` | The close call failed | Run the printed `az acr update ... --public-network-enabled false` |
| Hosted agent test: 401 or 403 | The agent's gateway role isn't active yet | Wait 5 minutes, test again |
| Hosted agent `ended 'failed': ImageError: Container registry authentication failed` | The project identity can't pull from the registry | The deploy script grants AcrPull (Repository Reader on ABAC-mode registries); wait a few minutes after the role is added and deploy again |
| Hosted agent status `failed` | Image pull or start failure | Foundry portal › project › Agents › the agent › Logs; check the registry role and `authentication-as-arm` (the deploy script sets both) |
| Container app ends in `Failed` | Image pull (AcrPull not applied yet) or app start | Wait 2 minutes, run the deploy with `-SkipBuild`; logs: Azure portal › the app › Log stream |
| Web chat doesn't open | Opened outside the network | Open it in Edge on the jumpbox |
| Burst calls return 429 | A gateway limit (requests or tokens per minute) worked | Expected under load; see the AI Gateway rows on the dashboard |
