# 5. Validate

```powershell
./scripts/Invoke-SmokeTest.ps1 -DeploymentName ailz-dev
```

You (or the pipeline identity) must be a member of `sg-ailz-dev-aigw-users`. Group membership can take a few minutes
to reach new tokens; if the model tests return 401 or 403 right after you were added, sign in again with `az login`.

The run ends by writing a report to `test-results/`: `smoke-report-<timestamp>.md` (text), `.html` and `.pdf` (when Edge or Chrome is installed). For every test it records the expected result, the outcome, and each command or HTTP request with its status and raw response. See [Demo and test procedure](07-demo-and-test-procedure.md).

## What the tests prove

| Test | Proves | Lab |
|---|---|---|
| Gateway provisioned | The gateway resource is `Succeeded` | 01 |
| Foundry models account private and keyless | `publicNetworkAccess = Disabled`, `disableLocalAuth = true`: only the gateway's identity can call it, through a private endpoint | 12, 18 |
| Private endpoints approved | Every private endpoint in the network resource group is `Approved` | 18 |
| Baseline policies | The default workspace has gateway-scope `tokenLimit`, `requestRateLimit` and `costLimit` | 09 |
| Telemetry exporter | The OpenTelemetry exporter to Application Insights exists | 13 |
| Foundry project connection | The agents project has an `ApiManagement` connection to the gateway | 32 |
| Calls without a token are rejected | 401 or 403 without an Entra token | 11 |
| Chat alias answers | `chat` returns a completion with an Entra token: gateway → private routing → private endpoint → Foundry | 02 |
| Embeddings alias answers | `embeddings` returns a vector | 26 |
| Content filter | A jailbreak prompt returns 400. Marked inconclusive if the filter doesn't flag it | 08 |
| Token limit | `test-token-limit` (50 tokens per minute) returns 429 | 06 |
| Cost budget | `test-cost-limit` ($0.000001 per day) returns 403 | 07 |
| Failover | Eight calls to `test-failover` all succeed although its primary has 1K TPM: throttled calls move to the backup | 29 |
| MCP session | The Microsoft Learn MCP server initializes through the gateway | 04 |
| MCP tool names | Tools carry the `learn_` namespace | 04 |
| MCP block list | No tool matching `*code_sample*` is published | 05 |
| MCP tool call | An allowed search tool returns results | 05 |

## Check by hand

```powershell
$o = az deployment sub show -n ailz-dev --query properties.outputs -o json | ConvertFrom-Json
$token = az account get-access-token --scope https://ai.gateway.azure.com/.default --query accessToken -o tsv
$body = @{ model = 'chat'; messages = @(@{ role = 'user'; content = 'Hello' }) } | ConvertTo-Json
Invoke-RestMethod -Method Post -Uri "$($o.AI_GATEWAY_MODELS_ENDPOINT.value)/chat/completions" `
  -Headers @{ Authorization = "Bearer $token" } -ContentType 'application/json' -Body $body
```

In the portal: open the gateway **aigw-ailz-dev-eus2** and look at **Monitoring** for token use per caller, and
**Policies** for the baseline. In Application Insights, **Logs**, the gateway's traces and metrics arrive within a few
minutes of the first calls.

## Use a model from a Foundry prompt agent

In the Foundry portal, open project **agents**, create a prompt agent, and select the model
`aigw-ailz-dev-eus2-model-gateway/chat`. Its calls go through the gateway with the project's managed identity.
