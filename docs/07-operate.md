# 7. Operate

Every change follows the same loop: **edit `deployments/contoso/landing-zone.yaml` → pre-check → deploy (with `-WhatIf` first)**.

## Common changes

![The eight common changes: the configuration lines to change, the commands to run, and the result](media/operate-changes.svg)

Each change in the animation was validated with the pre-check on a copy of this landing zone's configuration.

| I want to... | Change in the configuration | Then run |
|---|---|---|
| Give an app team access | Add `{ objectId: <group>, type: Group }` to `environments.<env>.access.runtimePrincipals` | `Deploy-LandingZone.ps1 -Environment <env> -Layer environments` |
| Change limits or budgets | `environments.<env>.governance` (per environment) or `aiGateway.baseline` (gateway-wide) | `-Environment <env> -Layer environments` / `-Layer platform,postdeploy` |
| Add model capacity | `environments.<env>.foundry.models.<model>.capacity` | Pre-check (quota), then `-Environment <env> -Layer environments` |
| Change the model behind `chat` | `environments.<env>.foundry.models.primary` | Same as above. Apps and agents keep calling the same alias |
| Add an MCP server | Add it to `aiGateway.mcpServers` | `-Layer platform` (shared) or `-Layer environments` (per environment) |
| Add an environment | Set `environments.test.enabled: true` and fill it in; add its spoke range | Pre-check, then `-Environment test -Layer environments,postdeploy`. With a new hub, also `-Layer connectivity` so the firewall allows the new spoke |
| Remove an environment | `enabled: false` | `Remove-LandingZone.ps1 -Environment <env>` |
| Turn on the gateway IP filter | `aiGateway.baseline.allowedClientCidrs`. Include the **hub firewall's public IP**: agents reach the gateway through it | `-Layer platform,postdeploy` |

## How app teams use the landing zone

![An app team's session: endpoints, an Entra token, a model call through chat-dev, MCP tools and a blocked tool](media/operate-app-teams.svg)

A real session against the dev environment (the gateway host is replaced; the token is never shown).

| Need | How |
|---|---|
| Call a model from code | OpenAI-compatible SDK, base URL `https://<gateway-host>/default/models/openai/v1`, Microsoft Entra token for `https://ai.gateway.azure.com/.default`, `model` = the alias (`chat-dev`, or `chat` with a gateway per environment) |
| Build a prompt agent | Foundry portal (from the jumpbox), project `agents` of their environment, model `<gateway>-model-gateway/chat-<env>` |
| Use MCP tools | `https://<gateway-host>/default/toolservers/<name>/mcp` with the same token. Stateless JSON-RPC: `tools/list`, `tools/call`, no session needed. Blocked tools are listed but refused when called (`isError: true`) |
| See their usage | AI Gateway workbook, filtered by their identity (see [Monitor](06-monitor.md)) |

The values are the outputs of their environment's deployment:

```powershell
az deployment sub show -n ailz-env-dev --subscription <sub> --query properties.outputs -o json
```

## Routine checks

![Routine checks: smoke tests, top consumers, 429 and 403 per day, failovers, quota headroom, budgets](media/operate-routine-checks.svg)

Real checks against this landing zone (caller IDs replaced). Every command in it can be copied and run as is.

| Frequency | Check |
|---|---|
| After every change | `./scripts/Invoke-SmokeTest.ps1 -Config ... -Environment <env>` |
| Weekly | AI Gateway workbook: top consumers, 429 and 403 trends, failovers |
| Monthly | Azure budgets per environment; model quota headroom; rotate runtime API keys if you use any |
| When an alert fires | See the alert table in [Monitor](06-monitor.md) |
