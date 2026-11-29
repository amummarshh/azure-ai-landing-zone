# Azure AI Landing Zone with AI Gateway

Bicep for a production-ready **Agent Landing Zone** with a dedicated **Azure AI Gateway** in front of every
model and MCP tool. Built from two Microsoft references and reduced to what production needs:

- [Agent Landing Zone](https://azure.github.io/AI-Landing-Zones/agent-landing-zone/deploy-infra-only/): Foundry,
  Agent Service standard setup and Zero Trust networking, rebuilt in plain Bicep (no azd hooks)
- [AI Gateway labs](https://azure.github.io/aigateway/labs/quickstart/): 20 of the 35 labs (identity, private
  routing, content safety, token, request and cost limits, routing, failover, MCP governance and telemetry)

Apps and agents never call Foundry directly. Foundry has key auth and public access turned off, so its only
caller is the gateway's managed identity, through a private endpoint.

```mermaid
flowchart LR
  subgraph Callers
    A[Foundry prompt agents]
    B[Apps / agent frameworks]
  end
  subgraph Hub["Hub VNet (connectivity subscription)"]
    FW[Azure Firewall]
    BAS[Bastion]
    DNS[Private DNS zones]
    MDP[Managed DevOps Pool]
  end
  subgraph Spoke["Spoke VNet (landing zone subscription)"]
    GW["AI Gateway<br/>token, rate and cost limits<br/>content safety, failover"]
    FM["Foundry models account<br/>gpt-5-mini, gpt-5-mini-dz, embeddings"]
    FA["Foundry agents account + project"]
    DATA["Cosmos DB, AI Search, Storage<br/>(agent standard setup)"]
    KV[Key Vault]
    AC[App Configuration]
  end
  MCP[Microsoft Learn MCP]
  OBS[Log Analytics + App Insights]
  A -- project connection --> GW
  B -- Entra token --> GW
  GW -- managed identity, private routing --> FM
  GW -- allow and block lists --> MCP
  FA --> DATA
  GW -- OpenTelemetry --> OBS
  Spoke <-- peering --> Hub
```

## What gets deployed

| Area | Resources | Source |
|---|---|---|
| Network | Spoke VNet (/21) with agent, gateway, private endpoint, apps and jumpbox subnets, NSGs, route table to the firewall. **hubSpoke**: peering and DNS links to the hub. **standalone**: own firewall, Bastion and DNS zones | ALZ, lab 18 |
| Foundry | Models account (only the gateway calls it) and agents account with project, capability hosts and network injection | ALZ, labs 02, 12 |
| Agent data | Dedicated Cosmos DB, AI Search and Storage, keyless and private | ALZ |
| Gateway | AI Gateway with private routing, user-assigned backend identity, Foundry provider, aliases `chat` and `embeddings`, Microsoft Learn MCP server | Labs 01–05, 12, 18 |
| Governance | Per-caller token limits (minute and day), request rate limits, dollar budgets, gateway-wide baseline, subscription budget | Labs 06, 07, 09 |
| Safety | Foundry content filter (hate, sexual, violence, self-harm, jailbreak, protected material) and gateway content safety policies | Lab 08 |
| Routing | Priority routing with failover on 429 and 5xx to a separate DataZoneStandard deployment | Labs 22, 29 |
| Access | Entra-only by default: AI Gateway Models User and Tools User for a group and the workload identity | Labs 10, 11 |
| Observability | Log Analytics, Application Insights with OTLP, gateway OpenTelemetry export, diagnostic settings | Lab 13 |
| Integration | Foundry project connection to the gateway, App Configuration with every endpoint | Lab 32 |
| CI/CD | Azure Pipelines: validate, deploy, smoke test, prod approval; Managed DevOps Pool in the hub | Lab 21 (adapted) |

## Repository layout

```
infra/
  main.bicep                 subscription-scope entry point
  core/                      agent-landing-zone, ai-gateway, foundry-models, model-provider, model-aliases, identities
  security/                  runtime-rbac, backend-rbac, private-networking, content-safety
  governance/                token-limits, request-rate-limits, cost-budgets, gateway-baseline
  routing/                   model-routing, model-failover
  tools/                     mcp-servers, mcp-policies
  observability/             application-insights, otel-export, diagnostic-settings
  integration/               agent-gateway-connection, app-configuration
  network/                   vnet, firewall, bastion, jumpbox, private-dns, hub-peering
  data/                      agent-standard-setup
  modules/                   shared types, DNS zone names, private endpoint helpers
bootstrap/                   prerequisite hub and Managed DevOps Pool (connectivity subscription)
params/                      dev.bicepparam, prod.bicepparam
scripts/                     prerequisite, deploy, post-deployment, smoke test and teardown scripts
pipelines/                   Azure Pipelines YAML
tests/smoke/                 Pester smoke tests
docs/                        step-by-step guides
```

## Deploy

Follow the guides in order:

1. [Prerequisites](docs/01-prerequisites.md): tools, permissions, quota
2. [Prepare the environment](docs/02-prepare-environment.md): hub, identities, Azure DevOps
3. [Deploy from your machine](docs/03-deploy.md)
4. [Deploy with Azure Pipelines](docs/04-pipeline.md) (optional)
5. [Validate](docs/05-validate.md)
6. [Operate](docs/06-operations.md): onboard app teams, change limits, tear down, troubleshoot

7. [Demo and test procedure](docs/07-demo-and-test-procedure.md): step-by-step demo with expected results, and the smoke test report

8. [Customize for your environment](docs/08-customize.md): subscriptions, regions, hub and spoke addresses, models, limits, features

The short version, once the prerequisites are in place:

```powershell
./scripts/bootstrap/01-Test-Prerequisites.ps1 -DevSubscriptionId <dev> -ConnectivitySubscriptionId <conn>
./scripts/bootstrap/02-Deploy-Hub.ps1        -ConnectivitySubscriptionId <conn>
./scripts/bootstrap/03-New-Identities.ps1    -DevSubscriptionId <dev> -ConnectivitySubscriptionId <conn>
$env:RUNTIME_ACCESS_GROUP_ID = '<group id>'; $env:HUB_SUBSCRIPTION_ID = '<conn>'
$env:JUMPBOX_ADMIN_USERNAME = 'azureadmin'; $env:JUMPBOX_ADMIN_PASSWORD = Read-Host -MaskInput 'Jumpbox password'
./scripts/Deploy-LandingZone.ps1 -Environment dev -SubscriptionId <dev> -PostDeployment
./scripts/Invoke-SmokeTest.ps1 -DeploymentName ailz-dev
```

## Known limits

- The gateway resource type (`Microsoft.ApiManagement/aigateways@2026-11-01`) is newer than Bicep's type
  catalog, so the templates suppress warning BCP081.
- The gateway's **inbound** private endpoint is a preview that needs Microsoft to approve the
  `Microsoft.Network/AllowPrivateEndpoints` feature. Until then the gateway's runtime endpoint is public and
  protected by Entra ID, RBAC and an optional IP filter. Its **outbound** calls are private.
- At the time of writing, the gateway saves content safety policies but doesn't enforce them yet. The Foundry
  content filter on every deployment does the blocking today.
- The Foundry project connection to the gateway (lab 32) is an Emerging feature; it is off in prod by default.
- Gateway-wide baseline policies and the telemetry exporter can't be owned by ARM (see
  [Deploy](docs/03-deploy.md#what-the-post-deployment-script-does)), so `scripts/Invoke-PostDeployment.ps1`
  applies them from Bicep-defined values.
