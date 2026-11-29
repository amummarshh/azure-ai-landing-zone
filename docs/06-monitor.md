# 6. Monitor

Everything the landing zone emits goes to **one Log Analytics workspace** in `rg-<workload>-monitor-<region>`. The
insights layer adds **workbooks** (dashboards) and **alerts** on top of it.

## Where the data comes from

| Source | Destination | Contains |
|---|---|---|
| AI Gateway OpenTelemetry export | Application Insights `appi-<workload>-aigw-<region>`, stored in Log Analytics tables `OTelSpans`, `OTelLogs` (metrics in its Azure Monitor workspace) | Every call: caller identity (tenant, object and app IDs), alias, outcome, backend served, retries, policy evaluations, MCP tool calls, latency |
| Foundry models and agents accounts | Log Analytics (diagnostic settings: logs and all metrics) | Requests, tokens, errors, throttling, latency, estimated cost |
| Cosmos DB, AI Search, Storage, Key Vault | Log Analytics | Data plane logs and metrics |
| Azure Firewall | Log Analytics (resource-specific tables `AZFWApplicationRule`, `AZFWNetworkRule`) | Allowed and denied connections |
| Agents projects | Application Insights `appi-<workload>-<env>-<region>` (project connection) | Agent run traces (Foundry portal › Tracing) |

## Workbooks

Azure portal › **Monitor** › **Workbooks**, or the monitoring resource group › **Workbooks**:

| Workbook | Shows | Use it to |
|---|---|---|
| **AI Landing Zone - AI Gateway** | Calls by outcome (200, 401, 403, 429, 400), calls per caller and alias, token metrics, latency | Chargeback, finding noisy callers, checking limits work |
| **AI Landing Zone - Foundry models** | Tokens, requests, client and server errors, rate-limited calls, time to response, estimated cost, per models account (one per environment); activity of the agents accounts | Capacity planning; spotting throttling behind the gateway |
| **AI Landing Zone - Network and firewall** | **Denied traffic from the AI Gateway subnet** (should be empty), allowed vs. denied over time, top denied and allowed destinations | Catching blocked dependencies before users notice |

Data appears 2 to 5 minutes after the calls. Use the **Time range** selector at the top of each workbook.

### Application Insights directly

| Want | Where |
|---|---|
| A single gateway call end to end | Application Insights `appi-<workload>-aigw-<region>` › **Transaction search** |
| Token metrics as charts | Same resource › **Metrics** (OTLP metrics) |
| Agent runs | Foundry portal (jumpbox) › project › **Tracing**, or Application Insights `appi-<workload>-<env>-<region>` |

## Alerts

Sent to the action group `ag-<workload>-<region>` (emails from `monitoring.alertEmails`):

| Alert | Severity | Fires when | What to do |
|---|---|---|---|
| Firewall denied traffic from the AI Gateway subnet | 1 | Any denial from the gateway subnet in 15 minutes | Open the Network workbook, find the destination and port, allow it in the firewall policy. The gateway needs it |
| Foundry server errors (per environment) | 1 | More than 5 server errors in 15 minutes | Check Azure status for Foundry in the region. The `chat-<env>` alias fails over to the backup deployment |
| Foundry throttling (per environment) | 2 | More than 20 responses with 429 in 15 minutes | Raise `capacity` of the primary model, or lower per-caller limits |
| Foundry model availability below 99 % (per environment) | 2 | Average availability below 99 % over 15 minutes | Same as server errors |
| Many AI Gateway calls rejected | 3 | More than 50 calls with 429 or 403 in 15 minutes | AI Gateway workbook › calls per caller: a caller may be looping, or limits are too low for real use |
| Azure budget (per environment) | — | 80 % of the monthly budget spent, or 100 % forecast | Review the Foundry models workbook (estimated cost) and the AI Gateway workbook (top callers) |

Change thresholds in `infra/observability/insights.bicep`, then `Deploy-LandingZone.ps1 -Layer insights`.

## Useful queries (Log Analytics)

```kusto
// Tokens per models account, last 24 hours
AzureMetrics
| where ResourceProvider == 'MICROSOFT.COGNITIVESERVICES' and Resource has '-MODELS-' and MetricName == 'TotalTokens'
| summarize Tokens = sum(Total) by Resource

// What the firewall blocked, last hour
union AZFWNetworkRule, AZFWApplicationRule
| where TimeGenerated > ago(1h) and Action == 'Deny'
| summarize count() by SourceIp, Destination = coalesce(Fqdn, DestinationIp), DestinationPort
```

Next: [Operate](07-operate.md).

```kusto
// AI Gateway: calls per alias and caller, with outcomes, last 24 hours
OTelSpans
| where TimeGenerated > ago(24h) and Kind == 'Server' and Name startswith 'POST /default/models'
| extend Alias = tostring(Attributes['gen_ai.request.model']),
         Caller = tostring(Attributes['azure.ai_gateway.identity.claims.oid']),
         Outcome = tostring(Attributes['http.response.status_code'])
| summarize Calls = count() by Alias, Caller, Outcome
```
