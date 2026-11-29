# 7. Operate

Every change follows the same loop: **edit `config/landing-zone.yaml` → pre-check → deploy (with `-WhatIf` first)**.

## Common changes

| I want to... | Change in the configuration | Then run |
|---|---|---|
| Give an app team access | Add `{ objectId: <group>, type: Group }` to `environments.<env>.access.runtimePrincipals` | `Deploy-LandingZone.ps1 -Environment <env> -Layer environments` |
| Change limits or budgets | `environments.<env>.governance` (per environment) or `aiGateway.baseline` (gateway-wide) | `-Environment <env> -Layer environments` / `-Layer platform,postdeploy` |
| Add model capacity | `environments.<env>.foundry.models.<model>.capacity` | Pre-check (quota), then `-Environment <env> -Layer environments` |
| Change the model behind `chat` | `environments.<env>.foundry.models.primary` | Same as above. Apps and agents keep calling the same alias |
| Add an MCP server | Add it to `aiGateway.mcpServers` | `-Layer platform` (shared) or `-Layer environments` (per environment) |
| Add an environment | Set `environments.test.enabled: true` and fill it in; add its spoke range | Pre-check, then `-Environment test -Layer environments,postdeploy`. With a new hub, also `-Layer connectivity` so the firewall allows the new spoke |
| Remove an environment | `enabled: false` | `Remove-LandingZone.ps1 -Environment <env>` |
| Turn on the gateway IP filter | `aiGateway.baseline.allowedClientCidrs` | `-Layer platform,postdeploy` |

## How app teams use the landing zone

| Need | How |
|---|---|
| Call a model from code | OpenAI-compatible SDK, base URL `https://<gateway-host>/default/models/openai/v1`, Microsoft Entra token for `https://ai.gateway.azure.com/.default`, `model` = the alias (`chat-dev`, or `chat` with a gateway per environment) |
| Build a prompt agent | Foundry portal (from the jumpbox), project `agents` of their environment, model `<gateway>-model-gateway/chat-<env>` |
| Use MCP tools | `https://<gateway-host>/default/toolservers/<name>/mcp` with the same token |
| See their usage | AI Gateway workbook, filtered by their identity (see [Monitor](06-monitor.md)) |

The values are the outputs of their environment's deployment:

```powershell
az deployment sub show -n ailz-env-dev --subscription <sub> --query properties.outputs -o json
```

## Routine checks

| Frequency | Check |
|---|---|
| After every change | `./scripts/Invoke-SmokeTest.ps1 -Config ... -Environment <env>` |
| Weekly | AI Gateway workbook: top consumers, 429 and 403 trends, failovers |
| Monthly | Azure budgets per environment; model quota headroom; rotate runtime API keys if you use any |
| When an alert fires | See the alert table in [Monitor](06-monitor.md) |
