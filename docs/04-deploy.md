# 4. Deploy

One command deploys everything your configuration describes.

**Step 1: preview** (changes nothing):

**Command** (`<name>` is your deployment's name):

```powershell
./scripts/Deploy-LandingZone.ps1 -Config <name> -WhatIf
```

Example, for the deployment `contoso`:

```powershell
./scripts/Deploy-LandingZone.ps1 -Config contoso -WhatIf
```

**Step 2: deploy**:

**Command** (`<name>` is your deployment's name):

```powershell
./scripts/Deploy-LandingZone.ps1 -Config <name>
```

Example, for the deployment `contoso`:

```powershell
./scripts/Deploy-LandingZone.ps1 -Config contoso
```

If any environment has `features.jumpbox: true`, you're asked for the jumpbox password (or set
`$env:AILZ_JUMPBOX_PASSWORD` first). It's passed to Azure through a temporary file that is deleted right after, and is
never written to `.generated/` or Git.

![Deploying: the -WhatIf preview of every layer, then the deployment](media/deploy.svg)

The animation replays real runs against this landing zone (IDs are fictitious): the `-WhatIf` preview, layer by layer,
with a few resources and the summary line of each, then the deployment (about an hour in reality, shortened here).

How to read the preview:

| Symbol | Meaning |
|---|---|
| `+` create | A new resource will be created. Here: a budget per environment, because an alert email was added |
| `!` deploy | The resource is in the templates and will be deployed (created or updated). Re-runs show most resources this way |
| `*` ignore | Exists in Azure but isn't in the templates (for example alerts added by Azure or by policy). Left as is |
| `x` unsupported | What-if can't predict this resource type (for example the AI Gateway's newest sub-resources). It's still deployed |

On a first deployment, the preview stops after the first layer that doesn't exist yet: the later layers need its
outputs (for example the Log Analytics workspace ID), which only a real deployment creates.
## Checks the deploy runs first

Before anything is deployed, the deploy checks the configuration itself, so skipping the pre-check can't lead to a
deploy that fails halfway or changes another landing zone:

| When | What the deploy runs first |
|---|---|
| The run creates or changes environments, and **no full pre-check of these exact files passed in the last 24 hours** (never run, too old, or `landing-zone.yaml` or `landing-zone.env` edited since) | The **full pre-check**, with the same questions: when AI Search or Cosmos DB has no capacity, it offers another region and saves your answer, and the deploy then uses it |
| A full pre-check passed in the last 24 hours and the files are unchanged, a `-WhatIf` preview, or a run of other layers only | The **quick checks**: the file, names, address ranges, and that no other deployment uses this workload name in the same subscription. A few seconds, nothing in Azure |
| Either fails | The deploy stops, and nothing is deployed |

A deploy that fails because AI Search has no capacity forgets the pre-check result, so the next deploy checks again.
Running the pre-check yourself (step 6 of the runbook) is still the best order: you see and fix problems before you
start a long deploy.

## What happens

| # | Layer | Deployment name | Typical time | Creates |
|---|---|---|---|---|
| 1 | Monitoring | `<workload>-monitoring` | 2 min | `rg-<workload>-monitor-<region>`: Log Analytics, gateway Application Insights, alert action group |
| 2 | Connectivity (`hub.mode: new`) | `<workload>-connectivity` | 10–15 min | `rg-hub-<region>`: hub VNet, firewall, Bastion, DNS zones, gateway subnet |
| 3 | AI platform (`hub` / `dedicated`) | `<workload>-platform` | 3–5 min | `rg-<workload>-aigw-<region>`: AI Gateway, backend identity, MCP servers |
| 4 | Environment (each) | `<workload>-env-<name>` | 25–40 min | `rg-<workload>-<env>-<region>-network` / `-ai` / `-ops`: spoke, Foundry ×2, data, private endpoints, jumpbox; plus the environment's provider, aliases and roles on the gateway |
| 5 | Insights | `<workload>-insights` | 2 min | Workbooks and alerts in the monitoring resource group |
| 6 | Post-deployment | (per gateway) | 3–10 min | Gateway baseline policies; OpenTelemetry export to Application Insights |

Each layer's parameters are written to `deployments/contoso/.generated/<layer>.parameters.json` before it runs, so you can see exactly what
was deployed.

## Deploying layer by layer

The single command above deploys every layer in the right order. If you'd rather deploy the AI Landing Zone one layer
at a time, for example to review each layer before going on, or because different teams own the hub and the
environments, **run the layers in this order**. Each layer uses the outputs of the layers before it (for example the
Log Analytics workspace ID, the hub VNet, the AI Gateway), so a layer can only be deployed once the layers above it
exist.

Replace `prod` with each environment name in your configuration. Add `-WhatIf` to any step to preview it first.

`<name>` is your deployment's name, for example `contoso`.

| Step | Layer | Command | Typical time | Check before moving on |
|---|---|---|---|---|
| 0 | Pre-check | `./scripts/Test-LandingZoneConfig.ps1 -Config <name>` | 2–3 min | Ends with `Pre-check PASSED` |
| 1 | Monitoring | `./scripts/Deploy-LandingZone.ps1 -Config <name> -Layer monitoring` | 2 min | `rg-<workload>-monitor-<region>` has the Log Analytics workspace and Application Insights |
| 2 | Connectivity (`hub.mode: new` only) | `./scripts/Deploy-LandingZone.ps1 -Config <name> -Layer connectivity` | 10–15 min | Hub VNet, firewall and Bastion show `Succeeded` |
| 3 | AI platform (`aiGateway.placement: hub` or `dedicated` only) | `./scripts/Deploy-LandingZone.ps1 -Config <name> -Layer platform` | 3–5 min | The AI Gateway exists in `rg-<workload>-aigw-<region>` |
| 4 | Environments (one at a time) | `./scripts/Deploy-LandingZone.ps1 -Config <name> -Layer environments -Environment prod` | 25–40 min each | Spoke, Foundry and data resources exist. Repeat for every environment (dev, test, ...) |
| 5 | Insights | `./scripts/Deploy-LandingZone.ps1 -Config <name> -Layer insights` | 2 min | Dashboard *AI Landing Zone - Monitoring* and the workbooks are in the monitoring resource group |
| 6 | Post-deployment | `./scripts/Deploy-LandingZone.ps1 -Config <name> -Layer postdeploy` | 3–10 min | `OK` lines for the gateway baseline policies and the OpenTelemetry export |
| 7 | Smoke test | `./scripts/Invoke-SmokeTest.ps1 -Config <name> -Environment prod` | 2–5 min | No `Smoke tests: Failed` line; every test passes |
| 8 | Agents (optional) | See [the agent layer](#optional-the-agent-layer) below | 5–30 min | Each test script ends with `Result: N of N passed` |

Rules:

- **Keep the order.** Monitoring comes first. Connectivity and the AI platform come before the environments. Insights
  needs the environments (the dashboard lists their Foundry accounts). Post-deployment needs the gateways.
- **Steps 2 and 3 may not apply.** With `hub.mode: existing`, step 2 deploys nothing. With
  `aiGateway.placement: perEnvironment`, step 3 deploys nothing (each environment's gateway is deployed in step 4).
  Running them anyway is safe: the command just finishes.
- **Every step can be run again.** After a failure or a configuration change, fix the cause and run the same step
  again. It updates in place.
- **Adding an environment later:** run step 4 for the new environment, then steps 5 and 6 again so the dashboard and
  the gateway include it.

### Optional: the agent layer

Step 8 is not part of `Deploy-LandingZone.ps1`: it runs agents **on** the landing zone, to prove that agents reach their
models only through the AI Gateway and to put agent traffic on the dashboard. Each scenario is independent: deploy,
test and remove only the ones you need. All agent scripts run from **your machine**: the Foundry project and the web chat are private, so their calls are
relayed through the jumpbox (Azure Run Command). You only open the web chat in Edge on the jumpbox yourself. Full guide: [Agents](10-agents.md).

**Needs, before step 8:** steps 1–6 done for the environment, and in `environments.<env>.features`:

| Scenario | Needs |
|---|---|
| A. Prompt agent lab | `gatewayConnection: true` |
| B. Container App agent | `containerRegistry: true`, `containerAppsEnvironment: true` |
| C. Foundry hosted agent, with its web chat | `containerRegistry: true`, `containerAppsEnvironment: true` for its web chat (Foundry preview feature) |

If a feature is off, turn it on and run step 4 again for that environment.

`<name>` is your deployment's name, for example `contoso`.

| Step | Scenario | Command | Typical time | Check before moving on |
|---|---|---|---|---|
| 8a | A. Prompt agent lab | `./scripts/agents/Start-PromptAgentLab.ps1 -Config <name> -Environment prod` | 5 min | Choose `6` (run all), then `Q`: `Result: 25 of 25 passed`, agent deleted |
| 8b | B. Deploy the Container App agent | `./scripts/agents/Deploy-ContainerAppAgent.ps1 -Config <name> -Environment prod` | 8 min | `Container app ailz-chat-agent is running` and the web chat URL; `Registry ... closed again` |
| 8c | B. Test it | `./scripts/agents/Test-ContainerAppAgent.ps1 -Config <name> -Environment prod` | 5 min | `Result: 6 of 6 passed` (includes the Microsoft Learn grounding test); the web chat opens in Edge on the jumpbox |
| 8d | C. Deploy the hosted agent and its web chat | `./scripts/agents/Deploy-HostedAgent.ps1 -Config <name> -Environment prod` | 15 min | `Hosted agent ailz-hosted-agent version 1 is active`; `AI Gateway Models User on chat-<env>`; `Container app ailz-hosted-agent-chat is running` and its URL |
| 8e | C. Test it (your machine, 5 minutes after 8d) | `./scripts/agents/Test-HostedAgent.ps1 -Config <name> -Environment prod` | 5 min | `Result: 6 of 6 passed` (includes the Microsoft Learn grounding test and a message through its web chat) |
| 8f | Remove when done | `./scripts/agents/Remove-ContainerAppAgent.ps1` and `./scripts/agents/Remove-HostedAgent.ps1`, each with `-Config <name> -Environment prod` | 2 min each | `... removed.` (the hosted agent's remove deletes its web chat too; the prompt lab deletes its own agent) |

Rules for the agent layer:

- **Any order, any subset.** A, B and C don't depend on each other.
- **Building the images asks first.** Steps 8b and 8d open the private registry to the Azure build service for the
  build only, after you answer `y`, and always close it again.
- **Every step can be run again.** A second deploy builds a new image and updates the agent in place.
- **Remove before deleting the landing zone** is not required: `Remove-LandingZone.ps1` deletes the resource groups
  the agents live in. Remove them earlier to stop their cost.
- **See the traffic** on the dashboard *AI Landing Zone - Monitoring*: AI Gateway rows in 5–15 minutes, Foundry rows
  10–20 minutes later.

## Redeploying after a change

You don't have to deploy everything again after a change. Each layer is a separate Azure deployment, so `-Layer`
deploys only the layers you name, and `-Environment` only the environments you name. The other layers are left as they
are: the script reads what they created (names, IDs, addresses) from their deployment records.

**Always the same three steps:** change `deployments/contoso/landing-zone.yaml`, preview the layer with `-WhatIf`, then deploy it.

| You changed | Layer to deploy again |
|---|---|
| An environment's settings: `features` (for example `testAliases`, `modelsProject`, `jumpbox`, `containerRegistry`), models, limits, `access` | `-Layer environments -Environment <env>` |
| Firewall or hub settings (`firewall`, `hub`) | `-Layer connectivity` |
| The AI Gateway's settings (`aiGateway`, baseline limits, MCP servers) | `-Layer platform`, then `-Layer postdeploy` |
| Dashboard, workbooks or alerts | `-Layer insights` |
| Added an environment | `-Layer environments -Environment <new env>`, then `-Layer insights,postdeploy` (so the dashboard and the gateway include it) |

Example: after turning on `testAliases` for prod, preview the environment layer:

**Command** (`<name>` is your deployment's name):

```powershell
./scripts/Deploy-LandingZone.ps1 -Config <name> -Layer environments -Environment prod -WhatIf
```

Example, for the deployment `contoso`:

```powershell
./scripts/Deploy-LandingZone.ps1 -Config contoso -Layer environments -Environment prod -WhatIf
```

The preview lists what would be created (`+`), changed (`~`) or deleted (`-`); `!` lines are redeployed unchanged.
Then deploy it:

**Command** (`<name>` is your deployment's name):

```powershell
./scripts/Deploy-LandingZone.ps1 -Config <name> -Layer environments -Environment prod
```

Example, for the deployment `contoso`:

```powershell
./scripts/Deploy-LandingZone.ps1 -Config contoso -Layer environments -Environment prod
```

`-Layer` accepts `all` (the default), `monitoring`, `connectivity`, `platform`, `environments`, `insights` and
`postdeploy`, several separated by commas. The first deployment of a landing zone deploys the layers in that order
([Deploying layer by layer](#deploying-layer-by-layer)); a layer can only be deployed on its own once the layers before
it exist.

## Re-running

Every layer is idempotent: running the command again with the same configuration changes nothing. If a layer fails
because a new role assignment hadn't taken effect yet, the script retries it once after two minutes.

## Check the result

```powershell
az deployment sub list --subscription <sub> --query "[?starts_with(name, 'ailz-')].{name:name, state:properties.provisioningState}" -o table
```

Every layer should show `Succeeded`. Then run the [tests](05-test-and-report.md).

## After the first deployment

| To do | How |
|---|---|
| Change the jumpbox password | Azure portal › the VM › **Reset password**, or Ctrl+Alt+End inside the VM |
| Give app teams access | Add their group to `access.runtimePrincipals` of their environment and deploy again |
| Look at the dashboards | [Monitor](06-monitor.md) |

Next: [Test and report](05-test-and-report.md).
