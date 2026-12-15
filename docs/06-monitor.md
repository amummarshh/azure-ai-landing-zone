# 6. Monitor

Everything the landing zone emits goes to **one Log Analytics workspace** in `rg-<workload>-monitor-<region>`. The
insights layer adds a **dashboard**, **workbooks** and **alerts** on top of it.

## Where the data comes from

| Source | Destination | Contains |
|---|---|---|
| AI Gateway OpenTelemetry export | Application Insights `appi-<workload>-aigw-<region>`, stored in Log Analytics tables `OTelSpans`, `OTelLogs` (metrics in its Azure Monitor workspace) | Every call: caller identity (tenant, object and app IDs), alias, outcome, backend served, retries, policy evaluations, MCP tool calls, latency |
| Foundry models and agents accounts | Log Analytics (diagnostic settings: logs and all metrics; metrics only if no other setting was created first, see below) | Requests, tokens, errors, throttling, latency, estimated cost |
| Cosmos DB, AI Search, Storage, Key Vault | Log Analytics | Data plane logs and metrics |
| Azure Firewall | Log Analytics (resource-specific tables `AZFWApplicationRule`, `AZFWNetworkRule`) | Allowed and denied connections |
| Agents projects | Application Insights `appi-<workload>-<env>-<region>` (project connection) | Agent run traces (Foundry portal › Tracing) |

The monitoring package has three parts, all deployed by the insights layer:

| Part | For | Where |
|---|---|---|
| **Dashboard** `AI Landing Zone - Monitoring` | One page for the three sources: Foundry (models and agents), AI Gateway, firewall | Azure portal › **Dashboard** |
| **Workbooks** | Drill-down per source, with a time range picker | Azure portal › **Monitor** › **Workbooks** |
| **Alerts** and **budgets** | Being told when something needs action | Email to `monitoring.alertEmails` |

## Dashboard: everything on one page

### Configure it

The dashboard is on by default. Its settings are in the `monitoring` section of `deployments/contoso/landing-zone.yaml`:

```yaml
monitoring:
  alertEmails:
    - ${env:AILZ_ALERT_EMAIL}
  dashboard:
    enabled: true        # false: no dashboard (workbooks and alerts are still deployed)
    name: auto           # resource name; auto = dash-<workload>-<region>
```

Deploy (or update) it with the insights layer only. It takes about 2 minutes and changes nothing else:

**Command** (`<name>` is your deployment's name):

```powershell
./scripts/Deploy-LandingZone.ps1 -Config <name> -Layer insights
```

Example, for the deployment `contoso`:

```powershell
./scripts/Deploy-LandingZone.ps1 -Config contoso -Layer insights
```

Run this again after adding an environment: the dashboard adds that environment's Foundry accounts automatically.

![Configuring monitoring: the settings, deploying the insights layer, and what it deploys](media/monitor-configure.svg)

The animation replays a real run against this landing zone (IDs and names are fictitious): the `monitoring` settings, the insights layer deployment, then the dashboard, the three workbooks and the eight alerts it deployed.

### Open it

Azure portal › **Dashboard** › **Browse all dashboards** › **AI Landing Zone - Monitoring** (resource group
`rg-<workload>-monitor-<region>`). Use **Share** to publish it to your team, and the time picker at the top
(default: past 24 hours) to change the period. People who open it need **Reader** on the monitoring resource group and
**Log Analytics Reader** on the workspace.

### What's on it

![The AI Landing Zone - Monitoring dashboard, tile by tile](media/monitor-dashboard.svg)

A simulation of the dashboard, drawn from the real results of its tiles over a week of this landing zone's smoke tests (IDs are fictitious). The tiles load, then each one is outlined and explained. About 90 seconds.

Every tile is a Log Analytics query on the landing zone workspace, so the dashboard needs no access to the resources
themselves and covers every environment:

The Foundry tiles read the accounts' **request logs** (`AzureDiagnostics`, category `RequestResponse`), not their
metrics. A Foundry account sends its metrics to only **one** of its diagnostic settings, the one created first; logs
go to all of them. Where Azure Policy adds its own diagnostic setting before the landing zone does, the landing zone
workspace gets no `AzureMetrics` for that account, but it always gets the logs. Estimated cost is only in the metrics:
see the account's **Metrics** blade (*Foundry model estimated cost*) or Cost Management.


| Row | Tile | Type | Shows |
|---|---|---|---|
| Foundry models | Requests per environment | Stacked columns, per hour | Model requests per environment |
| | Latency | Line, per hour | Average milliseconds per request, per environment |
| | Usage per environment | Table | Requests, input and output tokens, **throttled (429)**, other errors (4xx and 5xx) |
| Foundry agents | Calls per environment | Stacked columns, per hour | Requests to each environment's agents account |
| | Calls, errors and latency | Table | Per environment |
| AI Gateway | Calls by outcome | Stacked columns, per hour | Model and MCP tool calls by HTTP status: 200, 400 (content filter), 401, 403, 429 |
| | Calls per alias | Table | Calls, succeeded, **rejected** (401, 403, 429), 95th percentile latency |
| | Top callers | Table | Microsoft Entra object ID and app ID, for chargeback |
| | MCP tool calls | Table | Per tool server and outcome |
| | Model that answered, per alias | Table | Calls per alias and answering model: with `chat-auto` it shows which models model router picked; on `chat-<env>` it shows failover to the backup |
| Firewall | Allowed and denied | Stacked columns, per hour | Application and network rules |
| | Denied from the AI Gateway subnet | Table | **Should be empty.** A row means the gateway is missing a dependency (see the alert below) |
| | Top denied destinations | Table | All sources |

The AI Gateway's endpoint is public, so it also receives anonymous probes from the internet (thousands of `404`s a day,
which get nowhere without a token). The dashboard counts only model and tool calls, so those don't distort the numbers.

### Sample: what it showed in this landing zone

A week of the dev and prod smoke tests (IDs replaced). **Calls per alias:**

| AI Gateway alias | Calls | Succeeded | Rejected | P95 ms | Why |
|---|---|---|---|---|---|
| `test-failover-dev` | 40 | 40 | 0 | 4,021 | None: when the primary model throttled, the backup answered |
| `test-token-limit-dev` | 25 | 20 | 5 | 1,670 | 429: token limit reached, as the test expects |
| `chat-dev` | 16 | 6 | 5 | 9,739 | 401: calls without a token. Not counted as rejected: 5 jailbreak prompts blocked by the content filter (400) |
| `chat-prod` | 16 | 5 | 5 | 22,494 | 401 (no token) and one 403. Also 4 jailbreaks blocked (400) and 2 server errors (500) |
| `test-cost-limit-dev` | 10 | 5 | 5 | 1,594 | 403: daily budget used up, as the test expects |

**Top denied destinations:**

| Source → destination | Port | Denied | Meaning |
|---|---|---|---|
| `10.10.4.196` (dev jumpbox) → `config.edge.skype.com` | 443 | 32 | Windows telemetry from the jumpbox. Harmless; allow it if you want |
| `10.10.4.196` → `www.msftconnecttest.com` | 80 | 1 | Windows connectivity check. Harmless |

The **Denied from the AI Gateway subnet** tile stayed empty: the gateway had every dependency it needs.

To change a tile or add one, edit `infra/observability/dashboard.bicep` (each tile is a title, a chart type and a KQL
query) and redeploy the insights layer. Changes you make in the portal are overwritten by the next deployment, so save
them as a copy (**Save as**) or put them in the Bicep.

## Workbooks

Azure portal › **Monitor** › **Workbooks**, or the monitoring resource group › **Workbooks**:

| Workbook | Shows | Use it to |
|---|---|---|
| **AI Landing Zone - AI Gateway** | Calls by outcome (200, 401, 403, 429, 400), calls per caller and alias, token metrics, latency | Chargeback, finding noisy callers, checking limits work |
| **AI Landing Zone - Foundry models** | Tokens, requests, throttling (429), client and server errors and duration per models account and deployment (from request logs); estimated cost (from metrics); requests to the agents accounts | Capacity planning; spotting throttling behind the gateway |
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
// Requests, tokens and throttling per models account and deployment, last 24 hours
AzureDiagnostics
| where TimeGenerated > ago(24h) and ResourceProvider == 'MICROSOFT.COGNITIVESERVICES' and Resource has '-MODELS-'
    and Category == 'RequestResponse'
| extend p = parse_json(properties_s)
| summarize Requests = count(), InputTokens = sum(tolong(p.promptTokens)), OutputTokens = sum(tolong(p.completionTokens)),
    Throttled = countif(ResultSignature == '429') by Resource, Deployment = tostring(p.modelDeploymentName)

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
