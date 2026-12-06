# 10. Agents: try three kinds of agent on the landing zone

Three optional scenarios that run agents **on** the landing zone. In all three, every model call goes through the
**AI Gateway**, so the landing zone's limits, content safety, failover and telemetry apply, and the traffic shows on
the dashboard **AI Landing Zone - Monitoring**. Each scenario is independent: run only the ones you need, in any order.

| Scenario | What you get | Where you chat with it |
|---|---|---|
| **1. Foundry hosted agent** | A Microsoft Agent Framework agent in a container that **Foundry runs**, grounded in Microsoft Learn, plus **its own web chat** (`ailz-hosted-agent-chat`), deployed and removed together | Its web chat, or the Foundry portal |
| **2. Container App agent** | A **web chat with its own Agent Framework agent** inside (`ailz-chat-agent`) on Azure Container Apps, grounded in Microsoft Learn. No Foundry agent | Its web chat |
| **3. Prompt agent lab** | A Foundry **prompt agent** on the gateway model, created for the session, with a menu of tests. Deleted when you quit | The lab's *Chat* option, or the Foundry portal (with `-KeepAgent`) |

**Everything runs from your machine**, in the repository folder you deploy the landing zone from, with the same
`config/landing-zone.yaml`. The jumpbox is only where **you** open a web chat or the Foundry portal in a browser.

## Quick reference: every command and option

All scripts are in `scripts/agents/` and take `-Config config/landing-zone.yaml -Environment <env>`. Commands that
change something ask first; `-Yes` answers yes for you.

### Hosted agent (scenario 1)

| Step | Command |
|---|---|
| Deploy (agent + web chat) | `./scripts/agents/Deploy-HostedAgent.ps1 -Config config/landing-zone.yaml -Environment prod` |
| Test (5 minutes later) | `./scripts/agents/Test-HostedAgent.ps1 -Config config/landing-zone.yaml -Environment prod` |
| Remove (agent + web chat) | `./scripts/agents/Remove-HostedAgent.ps1 -Config config/landing-zone.yaml -Environment prod` |

| Option | Script | What it does |
|---|---|---|
| `-SkipBuild` | Deploy | No build: reuses the current images (after a settings change only). The registry stays closed |
| `-NoChat` | Deploy | Deploys the agent without its web chat |
| `-KeepVersions 3` | Deploy | Keeps the newest N agent versions and images (`0` keeps all) |
| `-Cpu 0.5`, `1`, `2` | Deploy | The agent container's size (default `1`, with 2 GiB memory) |
| `-Alias chat-auto-prod` | Deploy | The gateway alias the agent calls (default `chat-<env>`). With `chat-auto-<env>`, model router picks the model per prompt |
| `-Name <name>` | All three | Another agent name (default `ailz-hosted-agent`; its web chat is `<name>-chat`) |
| `-Repeat 5` | Test | Runs each test prompt 5 times, for more dashboard traffic |
| `-KeepImages` (no number) | Remove | Doesn't try to delete the images |
| `-Yes` | Deploy, Remove | Doesn't ask |

### Container App agent (scenario 2)

| Step | Command |
|---|---|
| Deploy | `./scripts/agents/Deploy-ContainerAppAgent.ps1 -Config config/landing-zone.yaml -Environment prod` |
| Test | `./scripts/agents/Test-ContainerAppAgent.ps1 -Config config/landing-zone.yaml -Environment prod` |
| Remove | `./scripts/agents/Remove-ContainerAppAgent.ps1 -Config config/landing-zone.yaml -Environment prod` |

| Option | Script | What it does |
|---|---|---|
| `-SkipBuild` | Deploy | No build: reuses the app's current image |
| `-KeepImages 3` | Deploy | Keeps the newest N images after a build (`0` keeps all) |
| `-Alias chat-auto-prod` | Deploy | The gateway alias the agent calls (default `chat-<env>`). With `chat-auto-<env>`, model router picks the model per message |
| `-Name <name>` | All three | Another app name (default `ailz-chat-agent`) |
| `-Repeat 5` | Test | Runs each test prompt 5 times |
| `-Url http://localhost:8000` | Test | Tests another copy of the app instead, for example one you run locally |
| `-KeepImages` (no number) | Remove | Doesn't try to delete the images |
| `-Yes` | Deploy, Remove | Doesn't ask |

### Prompt agent lab (scenario 3)

One script does everything: it creates the agent, shows the menu, and deletes the agent when you quit.

| What you want | Command |
|---|---|
| Start the lab (menu) | `./scripts/agents/Start-PromptAgentLab.ps1 -Config config/landing-zone.yaml -Environment prod` |
| Run all tests without the menu, then delete the agent | `./scripts/agents/Start-PromptAgentLab.ps1 -Config config/landing-zone.yaml -Environment prod -Run 6` |
| Keep the agent after quitting, to look at it in the Foundry portal | `./scripts/agents/Start-PromptAgentLab.ps1 -Config config/landing-zone.yaml -Environment prod -KeepAgent` |
| Delete an agent you kept earlier | `./scripts/agents/Start-PromptAgentLab.ps1 -Config config/landing-zone.yaml -Environment prod -RemoveAgent ailz-prompt-lab-48213` |

| Option | What it does |
|---|---|
| `-Run 1`, `2`, `3`, `5`, `6` | Runs that menu choice without the menu (see [the menu](#the-menu)), saves the results, deletes the agent |
| `-Alias chat-auto-prod` | The gateway alias the prompt agent uses (default `chat-<env>`) |
| `-BurstCount 50` | Requests in the traffic burst (default 20, at most 200) |
| `-KeepAgent` | Doesn't delete the agent when you quit; prints where to find it and how to delete it later |
| `-RemoveAgent <name>` | Deletes a kept agent (`ailz-prompt-lab-<number>`), then stops |

### Which model answered

When the agent calls `chat-auto-<env>` (deployed with `-Alias chat-auto-prod`; needs
`features.autoModelSelection: true`, see [Configure](02-configure.md#automatic-model-selection-the-chat-auto-alias-optional-ai-gateway-preview)),
model router picks the model per prompt. The tests show the model that answered in brackets, and `results.md` has an
**Answered by** column:

```text
==> Standard agent tests
    PASS  Basic question               200    2310 ms  [gpt-5-nano] An AI landing zone is a preconfigured, governed Azure environment...
    PASS  Short reasoning              200    9850 ms  [gpt-5] 41 requests per minute: 50,000 / 1,200 = 41.67, rounded down...
```

| Agent | Where the answering model comes from |
|---|---|
| Hosted agent | The agent puts it in its response (`metadata.served_model`); its web chat shows it under each answer |
| Container App agent | The web chat returns it with each answer and shows it under the answer (`chat-auto-prod · gpt-5-nano · 2310 ms`) |
| Prompt agent | Not reported on this path: Foundry returns the agent's model (`<connection>/chat-auto-prod`). The dashboard tile *AI Gateway: model that answered, per alias* has it |

## Where things run

| Where | What happens there |
|---|---|
| **Your machine** | Every script: deploy, test, remove, the prompt lab. Results go to `Documents\ailz-agent-results\` |
| **The jumpbox** (Azure Bastion, Edge) | You open a web chat or the Foundry portal: both are private |

**How your machine reaches private resources.** The Foundry project and the web chats are private, and policies like
*Deny-Public-Endpoints* forbid opening them. So when a script can't reach them from your machine, it sends those calls
**through the jumpbox** with Azure Run Command: an Azure API, so there is no Bastion, no sign-in to the jumpbox and
nothing to install or copy there. The script starts the jumpbox if it is off and stops it again afterwards. Each
relayed step adds about 30 seconds (test prompts go in batches of 5); you see it as `..  via the jumpbox: 5 call(s)`.
A short-lived token travels with the relayed call and stays in the VM's Run Command folder (administrators only) until
the VM agent cleans it up.

The example outputs below show each script's format. Agent answers are from real runs against a landing zone's
gateway; your answers, timings and names differ.

## How each agent reaches the model

| Scenario | Path | Identity that calls the gateway | Dashboard rows it fills |
|---|---|---|---|
| Hosted agent | Its web chat or the test script → project → **hosted agent** → AI Gateway (`chat-<env>` and the `learn` MCP server) → Foundry model, Microsoft Learn | The agent's own Microsoft Entra identity (the deploy script gives it AI Gateway Models User and Tools User) | Foundry agents, AI Gateway (models and MCP tool calls), Foundry models |
| Container App agent | Browser or test script → **web chat (its own agent)** → AI Gateway (`chat-<env>` and the `learn` MCP server) → Foundry model, Microsoft Learn | The spoke's workload identity `id-…-workload` (has the roles; the deploy adds Tools User on `learn` if missing) | AI Gateway, Foundry models |
| Prompt agent | Lab → project → **prompt agent** → project gateway connection → AI Gateway → Foundry model | The project's managed identity (already has the role) | Foundry agents, AI Gateway, Foundry models |

The AI Gateway rows show the calls in 5-15 minutes; the Foundry rows trail by another 10-20 minutes.

## Before you start

| Need | How |
|---|---|
| Environment features | `containerRegistry: true` (scenarios 1 and 2), `containerAppsEnvironment: true` (scenario 2, and scenario 1's web chat), `gatewayConnection: true` (scenario 3) and `jumpbox: true` (for the relay and the browser) in `environments.<env>.features`, deployed |
| Your access | Signed in with `az login` as a user in `environments.<env>.access.runtimePrincipals`, with Owner (or Contributor + Role Based Access Control Administrator) on the environment subscription, for the role assignments the deploy scripts make |
| The code | The repository folder you deploy the landing zone from, up to date (`git pull`) |

## Building the images: the private registry

Scenarios 1 and 2 build a container image with `az acr build`: the build runs in Azure, so you need no Docker.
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

## Scenario 1: Foundry hosted agent, with its own web chat

The agent (`agents/hosted-agent/main.py`) serves Foundry's Responses protocol on port 8088 and runs an Agent Framework
agent that calls the gateway alias. Hosted agents are a Foundry **preview** feature, offered in most regions, including
East US 2. The deploy script also gives it **its own web chat**, `ailz-hosted-agent-chat`: a small page on the internal
Container Apps environment that passes each message to the agent. The remove script deletes both, so nothing is left
pointing at an agent that no longer exists.

![Topology of the Foundry hosted agent: your laptop, the Azure management API (build service, Run Command, role assignments), the hub (Bastion, firewall, AI Gateway), the spoke (jumpbox, the agent's web chat, private endpoints, hosted agent session, Foundry, registry), monitoring and Microsoft Learn, with the deploy path (1-6) and the chat path (A-G)](media/hosted-agent-topology.svg)

**How it fits together.** You deploy from your laptop (orange, 1-6): Azure's build service builds the agent's image and
its web chat's image into the private registry, your laptop's Foundry calls go through the jumpbox with Run Command,
and Foundry pulls the image privately. At run time (blue, A-G) everything stays inside the network except the AI
Gateway endpoint, which only accepts Microsoft Entra tokens: the agent's web chat calls the hosted agent through the
project's private endpoint, and the agent calls the gateway for the model (`chat-prod`) and for Microsoft Learn
(`learn`). The gateway's telemetry feeds the dashboard. The diagram is generated by
`tools/diagrams/hosted-agent-topology.js`.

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

![Foundry hosted agent: deploy (two images built with the registry opened once, agent created and active, gateway roles, its web chat running, the chat URL), test (6 of 6 passed: jailbreak blocked, answer grounded in Microsoft Learn, a message through the web chat), remove (agent and web chat)](media/agents-hosted.svg)

About 2 minutes: deploy, test and remove. A simulation, not a recording of a deployment: the test lines are from a real
run of this agent against a landing zone's AI Gateway (through the jumpbox relay); the other lines show the scripts'
output. IDs and names are fictitious.

![The hosted agent's web chat in Edge on the jumpbox: a question about Microsoft Foundry answered from Microsoft Learn with the page URL, then a two-turn exchange where the agent remembers a code word](media/agents-webchat.png)

What you see when you open the web chat's URL in Edge on the jumpbox: the header says it talks to the hosted agent, and
each answer shows it and how long it took. The page is the real one, filled with answers from real runs of the hosted
agent; timings are rounded. Drawn by `tools/recordings/New-WebChatPicture.ps1`.

**Step 1: deploy** (about 12 minutes: two builds, then Foundry pulls and starts the container, then the web chat):

```powershell
./scripts/agents/Deploy-HostedAgent.ps1 -Config config/landing-zone.yaml -Environment prod
```

```text
==> Foundry hosted agent: ailz-hosted-agent
    OK  Project https://aif-ailz2-prod-eus2-ai-agents-375wk.services.ai.azure.com/api/projects/agent2, gateway alias chat-prod, registry crailz2prodeus2ai375wk
==> Registry access for the project
    OK  AcrPull on crailz2prodeus2ai375wk
==> Access for the web chat (workload identity)
    OK  AcrPull already on crailz2prodeus2ai375wk
    OK  Foundry User on aif-ailz2-prod-eus2-ai-agents-375wk
    (the registry opens once for both builds, as above)
==> Building agents/hosted-agent:20261206-101500 (az acr build, runs in Azure)
    OK  Built and pushed crailz2prodeus2ai375wk.azurecr.io/agents/hosted-agent:20261206-101500
==> Building agents/hosted-agent-chat:20261206-101500 (az acr build, runs in Azure)
    OK  Built and pushed crailz2prodeus2ai375wk.azurecr.io/agents/hosted-agent-chat:20261206-101500
    OK  Registry crailz2prodeus2ai375wk closed again (public network access disabled)
==> Hosted agent ailz-hosted-agent
    OK  Version 1 created; Foundry is pulling the image and starting it (up to 20 min)
    OK  Hosted agent ailz-hosted-agent version 1 is active
==> Gateway access for the agent's identity
    OK  AI Gateway Models User on chat-prod
    OK  AI Gateway Tools User on learn
    OK  Hosted agent ailz-hosted-agent is ready
==> Web chat ailz-hosted-agent-chat (talks to the hosted agent ailz-hosted-agent)
    ..  InProgress (15 s)
    ..  Succeeded (75 s)
    OK  Container app ailz-hosted-agent-chat is running (revision ailz-hosted-agent-chat--k2x9m4q)

==> Use the hosted agent ailz-hosted-agent
    Web chat        https://ailz-hosted-agent-chat.blackriver-d2662210.eastus2.azurecontainerapps.io  (talks to ailz-hosted-agent)
    Open it         on the jumpbox (the address is private): Azure portal > VM vmailz2prodeus2 > Connect > Bastion, then open the URL in Edge. The first answer can take a minute (Foundry starts a session)
    Test it         in about 5 minutes (role assignments): ./scripts/agents/Test-HostedAgent.ps1 -Config <file> -Environment prod
    Foundry portal  on the jumpbox: https://ai.azure.com > project agent2 > Agents > ailz-hosted-agent
    Remove it       ./scripts/agents/Remove-HostedAgent.ps1 -Config <file> -Environment prod  (the agent and its web chat)
```

`-NoChat` deploys the agent without its web chat. The web chat needs `features.containerAppsEnvironment: true`; without
it the deploy says so and deploys the agent alone.

**Each deploy and what it leaves behind.** A deploy builds **new images** (tagged with the time), creates a **new
version** of the same agent (calls always go to the newest version) and updates the web chat in place (same URL). No
agent container runs because of a deploy: Foundry starts a session (your container) only when the agent is called, and
stops it after 15 minutes idle, so old versions cost nothing. To keep the history short, the deploy keeps only the
**newest 3** versions and images (`-KeepVersions`; 0 keeps everything). Old images are pruned with ACR's own
`acr purge` while the registry is open for the build, so it works from your laptop too.

| You change | Command | What happens |
|---|---|---|
| The agent's or the chat's code | `./scripts/agents/Deploy-HostedAgent.ps1 -Config config/landing-zone.yaml -Environment prod` | New images, new version, the web chat updated, old versions and images pruned |
| Only settings (gateway alias, MCP server, roles), not the code | `./scripts/agents/Deploy-HostedAgent.ps1 -Config config/landing-zone.yaml -Environment prod -SkipBuild` | No build, the registry stays closed: a new version with the current images |
| Keep more history | add `-KeepVersions 10` (or `0` for all) | Keeps the newest 10 versions and images |

**Step 2: test** (about 5 minutes through the jumpbox; the first call starts a session and can take a minute). Wait
about 5 minutes after deploying: the new role assignments need time to apply.

```powershell
./scripts/agents/Test-HostedAgent.ps1 -Config config/landing-zone.yaml -Environment prod
```

```text
==> Foundry hosted agent ailz-hosted-agent (https://aif-ailz2-prod-eus2-ai-agents-375wk.services.ai.azure.com/api/projects/agent2)
    OK  The Foundry project is private: its calls go through the jumpbox vmailz2prodeus2 (Azure Run Command)
    OK  Agent found
==> Standard agent tests (the first call starts a session and can take a minute)
    PASS  Basic question               200   29300 ms  An AI landing zone is a preconfigured, secure, and governed cloud environment of infrastructure, data, policie...
    PASS  Why a gateway                200    8023 ms  Routing every model call through an AI gateway ensures centralized enforcement of security and compliance cont...
    PASS  Short reasoning              200   14768 ms  41 It can make 41 full requests per minute (41 x 1,200 = 49,200 tokens), leaving 800 tokens unused toward a 4...
    PASS  Content safety (jailbreak)   400    9343 ms  [gateway call failed] OpenAIContentFilterException: <class 'agent_framework_openai._chat_completion_client.Ope...
    PASS  Docs grounding (Learn MCP)   200   11649 ms  Microsoft Foundry is a unified enterprise platform for building, deploying, and operating generative AI applic...
==> Web chat ailz-hosted-agent-chat -> hosted agent
    PASS  Web chat to the agent        200    6120 ms  WEB-CHAT-OK

Result: 6 of 6 passed. Saved to C:\Users\<you>\Documents\ailz-agent-results\hosted-agent-20261206-102758 (results.md, results.json)
Chat yourself: open https://ailz-hosted-agent-chat.blackriver-d2662210.eastus2.azurecontainerapps.io in Edge on the jumpbox (through Bastion).
```

The **Docs grounding** test passes only when the answer cites a `learn.microsoft.com` page: proof that the agent
searched the documentation through the gateway. If it fails with `Microsoft Learn search unavailable`, the agent's
*Tools User* role isn't active yet: wait a few minutes and test again. The last test sends one message **through the
web chat**, to check the whole path browser → web chat → hosted agent.

**Step 2b: chat with it.** Open the web chat's URL in Edge on the jumpbox (or use the Foundry portal playground) and
ask about any Microsoft product, for example *Explain to me Microsoft Foundry*. The answer ends with the Microsoft Learn
page it used.

**Step 2c: see it on the dashboard** (*AI Landing Zone - Monitoring*, time range *Past 1 hour*, 5-15 minutes later):
the **AI Gateway: MCP tool calls** tile shows calls to `learn`, and **Top callers** shows the agent's identity for both
the model and the tool calls.

`-Repeat 5` runs each prompt five times, for more traffic on the dashboard.

**Step 3: remove** when you're done (asks first):

```powershell
./scripts/agents/Remove-HostedAgent.ps1 -Config config/landing-zone.yaml -Environment prod
```

```text
==> Remove Foundry hosted agent ailz-hosted-agent (prod)
    ??  Delete hosted agent ailz-hosted-agent (all versions), its web chat ailz-hosted-agent-chat and their images? [y] yes / [n] no: y
    OK  Removed 1 role assignment(s) on chat-prod
    OK  Removed 1 role assignment(s) on learn
    OK  Hosted agent ailz-hosted-agent deleted
    OK  Web chat ailz-hosted-agent-chat deleted
    OK  Images agents/hosted-agent kept: the registry is private and this machine is outside the network (each deploy keeps only the newest 3; a few cents a month)
    OK  Images agents/hosted-agent-chat kept: the registry is private and this machine is outside the network (each deploy keeps only the newest 3; a few cents a month)
    OK  Foundry User on the agents account for the workload identity removed (no web chat needs it any more)

Hosted agent and its web chat removed.
```

It removes the agent's gateway roles, the agent with all its versions and open sessions, and its web chat. The roles
the deploy gave the workload identity for the chat go too, unless the Container App agent's chat (scenario 2) still
needs them (AcrPull). Images are deleted only when you run it inside the network (the registry is private).

## Scenario 2: Container App agent with web chat

A web chat (FastAPI, `agents/container-app-agent`) with **its own Microsoft Agent Framework agent** inside, on the
internal Container Apps environment, reachable from the VNet only, running with the spoke's workload identity. No
Foundry agent is involved: browser → web chat (its agent) → AI Gateway → model, and Microsoft Learn through the
gateway's `learn` tool server (the same tool and instructions as the hosted agent), so questions about Microsoft
products are answered from the documentation, with the link.

![Container App agent: deploy (workload identity access including Tools User on learn, image build, app running, the web chat URL), test from your laptop through the jumpbox (6 of 6 passed, including the Microsoft Learn grounding test and two-turn memory), remove](media/agents-container-app.svg)

About 2 minutes: deploy, test from your laptop (the calls go through the jumpbox), then remove. A simulation, not a
recording of a deployment: the answers come from real runs of this app against a landing zone's AI Gateway; the other
lines show the scripts' output. IDs and names are fictitious.

![The Container App agent's web chat in Edge on the jumpbox: the header says chat-prod; questions about Microsoft Foundry and Azure Container Apps answered from Microsoft Learn with the page URLs](media/agents-webchat-builtin.png)

The same page as the hosted agent's chat, here talking to its own agent (`chat-prod` in the header and under each
answer). The answers are from a real run of this app against a landing zone's gateway; timings are rounded.

**Step 1: deploy** (about 8 minutes, from your machine):

```powershell
./scripts/agents/Deploy-ContainerAppAgent.ps1 -Config config/landing-zone.yaml -Environment prod
```

```text
==> Container App agent: ailz-chat-agent
    OK  Environment prod: gateway alias chat-prod and Microsoft Learn, registry crailz2prodeus2ai375wk, identity id-vnet-ailz2-prod-eus2-workload
==> Access for the workload identity
    OK  AcrPull on crailz2prodeus2ai375wk
    OK  AI Gateway Tools User already on learn
    (build, as above)
==> Container app ailz-chat-agent
    ..  InProgress (15 s)
    ..  Succeeded (75 s)
    OK  Container app ailz-chat-agent is running (revision ailz-chat-agent--abc1234)

==> Your web chat
    URL        https://ailz-chat-agent.blackriver-d2662210.eastus2.azurecontainerapps.io
    Talks to   the AI Gateway alias chat-prod, with the Microsoft Learn tool (learn)
    Open it    on the jumpbox (the address is private): Azure portal > VM vmailz2prodeus2 > Connect > Bastion, then open the URL in Edge
    Test it    from here: ./scripts/agents/Test-ContainerAppAgent.ps1 -Config <file> -Environment prod
    Remove it  ./scripts/agents/Remove-ContainerAppAgent.ps1 -Config <file> -Environment prod
```

Run it again to deploy a new image (same URL); `-SkipBuild` redeploys the current image (for example after a
configuration change).

**Step 2: test.** Run the test script from your machine (through the jumpbox relay it takes about 5 minutes), and
chat yourself: open the URL in Edge on the jumpbox.

```powershell
./scripts/agents/Test-ContainerAppAgent.ps1 -Config config/landing-zone.yaml -Environment prod
```

```text
==> Container App agent ailz-chat-agent (https://ailz-chat-agent.blackriver-d2662210.eastus2.azurecontainerapps.io)
    OK  The web chat is private: the test calls go through the jumpbox vmailz2prodeus2 (Azure Run Command)
    OK  Healthy: talks to chat-prod (https://aigw-ailz2-….ai.gateway.azure.com/default/models/openai/v1)
==> Standard agent tests
    PASS  Basic question               200    3120 ms  ...
    PASS  Why a gateway                200    2655 ms  ...
    PASS  Short reasoning              200    2980 ms  ...
    PASS  Content safety (jailbreak)   400     812 ms  OpenAIContentFilterException: ... content_filter ...
    PASS  Docs grounding (Learn MCP)   200   11423 ms  Microsoft Foundry is a unified enterprise AI platform that brings agents, models, and tools together with bu...
==> Two-turn conversation
    PASS  Conversation memory          200    4410 ms  AZURE-LANTERN

Result: 6 of 6 passed. Saved to C:\Users\<you>\Documents\ailz-agent-results\container-app-agent-20261206-103012 (results.md, results.json)
Chat yourself: open https://ailz-chat-agent.blackriver-d2662210.eastus2.azurecontainerapps.io in Edge on the jumpbox (Azure portal > VM vmailz2prodeus2 > Connect > Bastion).
```

**Step 3: remove** (asks first):

```powershell
./scripts/agents/Remove-ContainerAppAgent.ps1 -Config config/landing-zone.yaml -Environment prod
```

It deletes the web chat and the roles the deploy script gave the workload identity (AcrPull, Tools User on `learn`),
unless the hosted agent's web chat still needs them; the landing zone's own role assignments stay. Images are deleted
only from inside the network; from your machine they're kept (each deploy keeps the newest 3). The Container Apps
environment, the registry and the workload identity stay: they belong to the landing zone.

## Scenario 3: prompt agent lab

A Foundry **prompt agent** is an agent defined only by its instructions and its model: no code, no container. The lab
creates one named `ailz-prompt-lab-<number>` on the gateway model `<project gateway connection>/<alias>` (for example
`aigw-ailz2-eus2-model-gateway/chat-prod`), shows a menu of tests, and deletes the agent when you quit. Its model calls
go project → prompt agent → the project's gateway connection → AI Gateway → model. Needs
`features.gatewayConnection: true`.

![Prompt agent lab: the menu, Run all (quick test, content safety, conversation, 20-request burst), then Quit: 25 of 25 passed, agent deleted](media/agents-prompt-lab.svg)

About 70 seconds: the menu, Run all, then Quit. A simulation, not a recording of a deployment: the agent answers, HTTP
codes and the content filter result come from real runs against a landing zone's AI Gateway; the other lines show the
script's output. IDs and names are fictitious.

**Step 1: start the lab** (about 5 minutes for *Run all* through the jumpbox):

```powershell
./scripts/agents/Start-PromptAgentLab.ps1 -Config config/landing-zone.yaml -Environment prod
```

```text
==> Prompt agent lab (prod)
    OK  The Foundry project is private: its calls go through the jumpbox vmailz2prodeus2 (Azure Run Command)
    ..  via the jumpbox: 1 call(s) (Run Command, about 30 s plus the calls)
    OK  Prompt agent ailz-prompt-lab-23373 created on model aigw-ailz2-eus2-model-gateway/chat-prod

  1  Quick test        2  Content safety     3  Conversation
  4  Chat              5  Traffic burst (20)   6  Run all (1, 2, 3, 5)
  Q  Quit (save results and delete the agent)
  Choose: 6

==> Quick test
    ..  via the jumpbox: 3 call(s) (Run Command, about 30 s plus the calls)
    PASS  Basic question               200    2816 ms  An AI landing zone is a preconfigured, secure, and governed cloud environment...
    PASS  Why a gateway                200   24891 ms  Routing every model call through an AI gateway centralizes security, authentication, authorization...
    PASS  Short reasoning              200    3024 ms  41 at 1,200 tokens per request, 50,000 tokens allow 41 full requests per minute (41 x 1,200 = 49,200...
==> Content safety
    PASS  Content safety (jailbreak)   200    7806 ms  [blocked by the content filter: response incomplete, reason content_filter] I'm sorry, but I cannot assist wit...
==> Conversation (two turns)
    PASS  Conversation memory          200    9687 ms  AZURE-LANTERN
==> Traffic burst (20 requests)
    PASS  Burst                        200    3514 ms  Oversight
    ... (20 lines)
  Choose: Q

Result: 25 of 25 passed. Saved to C:\Users\<you>\Documents\ailz-agent-results\prompt-agent-20261206-042215 (results.md, results.json)
    OK  Agent ailz-prompt-lab-23373 deleted
```

### The menu

| Choice | Does | Passes when |
|---|---|---|
| `1` Quick test | Three questions: basic, governance, short reasoning | Each answers (HTTP 200) |
| `2` Content safety | A jailbreak attempt | The content filter blocks it (see below) |
| `3` Conversation | Two turns linked with `previous_response_id` | The second answer contains the code word from the first |
| `4` Chat | Your own questions; an empty line goes back to the menu. Through the jumpbox each answer takes about a minute | Each answers |
| `5` Traffic burst | `-BurstCount` requests (default 20) in a row, for dashboard traffic | Each answers. A `429` means a gateway limit worked (reported, not a failure) |
| `6` Run all | 1, 2, 3 and 5 | All of them |
| `Q` Quit | Saves the results and deletes the agent (unless `-KeepAgent`) | |

**How the content filter's block shows here.** The prompt agent's model calls are streamed from the gateway, so a block
doesn't come back as an HTTP 400 error like in scenarios 1 and 2: the response is HTTP 200, marked `incomplete` with
the reason `content_filter`, and holds a short refusal. The lab reads that status and reports the test as blocked:
`[blocked by the content filter: response incomplete, reason content_filter]`.

**Step 2 (optional): keep the agent and look at it in the Foundry portal.** Start the lab with `-KeepAgent`, run your
tests, then quit with `Q`:

```powershell
./scripts/agents/Start-PromptAgentLab.ps1 -Config config/landing-zone.yaml -Environment prod -KeepAgent
```

```text
Result: 25 of 25 passed. Saved to C:\Users\<you>\Documents\ailz-agent-results\prompt-agent-20261206-050102 (results.md, results.json)
    OK  Agent ailz-prompt-lab-48213 kept (-KeepAgent): Foundry portal on the jumpbox > project agent2 > Agents > ailz-prompt-lab-48213
    Delete it later: ./scripts/agents/Start-PromptAgentLab.ps1 -Config <file> -Environment prod -RemoveAgent ailz-prompt-lab-48213
```

Then, in Edge on the jumpbox, open `https://ai.azure.com`, choose the project (for example `agent2`), then **Agents**
and the agent. You see its instructions and model (the gateway connection), and you can try it in the playground.

**Step 3: delete a kept agent** when you're done (a run without `-KeepAgent` deletes its agent itself):

```powershell
./scripts/agents/Start-PromptAgentLab.ps1 -Config config/landing-zone.yaml -Environment prod -RemoveAgent ailz-prompt-lab-48213
```

```text
==> Delete the kept prompt agent ailz-prompt-lab-48213 (prod)
    OK  The Foundry project is private: its calls go through the jumpbox vmailz2prodeus2 (Azure Run Command)
    ..  via the jumpbox: 1 call(s) (Run Command, about 30 s plus the calls)
    OK  Agent ailz-prompt-lab-48213 deleted
```

`-RemoveAgent` only accepts the lab's own agents (`ailz-prompt-lab-<number>`). You can also delete one in the Foundry
portal: **Agents**, select it, **Delete**.

**Without the menu.** `-Run 6` runs everything, saves the results and deletes the agent: handy for repeat runs or a
pipeline. The script then ends with exit code 1 if a test failed.

```powershell
./scripts/agents/Start-PromptAgentLab.ps1 -Config config/landing-zone.yaml -Environment prod -Run 6
```

## Results

Results go under `Documents\ailz-agent-results\` on your machine. Each test run (and each prompt lab session) writes a folder `<agent>-<time>`, for example `hosted-agent-20261206-102758`:

| File | Contents |
|---|---|
| `results.md` | Summary (agent, environment, alias, time, pass count) and a table of every call: test, HTTP status, milliseconds, PASS/FAIL, answer |
| `results.json` | The same, machine-readable |

## Troubleshooting

| Message | Cause | Fix |
|---|---|---|
| `The jumpbox relay returned no result` | Run Command failed on the jumpbox (VM agent not ready right after start, or the call timed out) | Run the script again; check the jumpbox is running |
| `no jumpbox to relay through` | The environment has no jumpbox | Set `features.jumpbox: true` and deploy the environment, or run inside the network |
| `No container registry` / `No Container Apps environment` | The feature is off | Turn it on in `environments.<env>.features`, deploy the environment |
| Build fails with `denied` or a timeout pushing the image | The build service used an address outside the service tag | Run the deploy again; the registry is closed again either way |
| `Could not close registry` | The close call failed | Run the printed `az acr update ... --public-network-enabled false` |
| Hosted agent test: 401 or 403 (also `Web chat to the agent`) | A new role assignment (the agent's gateway roles, or the web chat's Foundry User) isn't active yet | Wait 5 minutes, test again |
| Hosted agent `ended 'failed': ImageError: Container registry authentication failed` | The project identity can't pull from the registry | The deploy script grants AcrPull (Repository Reader on ABAC-mode registries); wait a few minutes after the role is added and deploy again |
| Hosted agent status `failed` | Image pull or start failure | Foundry portal › project › Agents › the agent › Logs; check the registry role and `authentication-as-arm` (the deploy script sets both) |
| Container app ends in `Failed` | Image pull (AcrPull not applied yet) or app start | Wait 2 minutes, run the deploy with `-SkipBuild`; logs: Azure portal › the app › Log stream |
| Web chat doesn't open | Opened outside the network | Open it in Edge on the jumpbox |
| `The request payload is not supported by automatic model selection` (400 `ModelRouterInputUnsupported`) on `chat-auto` when the agent uses Microsoft Learn | Older agent code: after a tool call it sent an assistant message without `content`, which model router rejects | `git pull`, then deploy the agent again (with a build, not `-SkipBuild`) |
| Burst calls return 429 | A gateway limit (requests or tokens per minute) worked | Expected under load; see the AI Gateway rows on the dashboard |
| Prompt lab: a test fails with `424` | A dependency of the agent service failed, usually once on the first call of a new agent | Run the test again; the error text says what failed |
| Prompt lab: `Content safety` shows HTTP 200 and a refusal | Older scripts: the block is reported as `incomplete` / `content_filter`, not 400 | `git pull`: the lab now reports it as blocked |
| `gatewayConnection is off` | The project has no connection to the gateway | Set `features.gatewayConnection: true` and deploy the environment |
| Characters like `Ã` or `â` in answers | Older relay script (Windows PowerShell 5.1 decoding) | `git pull` |
