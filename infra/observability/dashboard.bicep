// Azure portal dashboard "AI Landing Zone - Monitoring": one page for Foundry (models and agents), the AI Gateway and
// the Azure Firewall. Every tile is a Log Analytics query on the landing zone workspace, so the dashboard needs no
// access to the resources themselves, and works for any number of environments.
//   Azure portal > Dashboard > Browse all dashboards > "AI Landing Zone - Monitoring"
targetScope = 'resourceGroup'

param location string = resourceGroup().location
param dashboardName string
param logAnalyticsWorkspaceId string

@description('Foundry accounts per environment: [{ environment, models, agents }] (account names).')
param foundryAccounts array = []

@description('AI Gateway subnet ranges, for the "denied from the AI Gateway" tile.')
param gatewaySubnetRanges string[] = []

param tags object = {}

// ---- Shared KQL pieces ------------------------------------------------------------------------------------------
// Azure Monitor reports Foundry account names in upper case in AzureDiagnostics.Resource.
var accountRows = flatten(map(foundryAccounts, a => [
  '"${toUpper(a.models)}", "${a.environment}", "models"'
  '"${toUpper(a.agents)}", "${a.environment}", "agents"'
]))
var accountsTable = 'let accounts = datatable(Resource: string, Env: string, Kind: string) [${join(accountRows, ', ')}];'
var gatewayRanges = 'dynamic(["${join(gatewaySubnetRanges, '","')}"])'

// The Foundry tiles read the accounts' request logs (category RequestResponse), not their exported metrics
// (AzureMetrics). A Foundry account sends its metrics to only one of its diagnostic settings, the one created first,
// while logs go to all of them. Where Azure Policy adds its own diagnostic setting before the landing zone does,
// the landing zone workspace gets no metrics for that account, but it always gets the logs.
// Status: ResultSignature is the HTTP status; it is sometimes empty on a successful call, so errors count only >= 400.
func foundryRequests(accounts string, kind string) string => '${accounts}\nAzureDiagnostics\n| where Category == "RequestResponse"\n| join kind=inner (accounts | where Kind == "${kind}") on Resource\n| extend p = parse_json(properties_s), Status = toint(ResultSignature)'
var modelRequests = foundryRequests(accountsTable, 'models')
var agentRequests = foundryRequests(accountsTable, 'agents')

// ---- Tiles --------------------------------------------------------------------------------------------------------
// chart: '' = table, otherwise StackedColumn | Line | Pie. dims: x, y (and split) column names and types.
var tiles = [
  // Foundry models
  {
    x: 3, y: 2, w: 7, h: 4
    title: 'Foundry models: requests per environment'
    subtitle: 'Model requests, per hour'
    chart: 'StackedColumn'
    dims: { x: { name: 'TimeGenerated', type: 'datetime' }, y: [ { name: 'Requests', type: 'long' } ], split: [ { name: 'Env', type: 'string' } ] }
    query: '${modelRequests}\n| summarize Requests = count() by bin(TimeGenerated, 1h), Env'
  }
  {
    x: 10, y: 2, w: 7, h: 4
    title: 'Foundry models: latency'
    subtitle: 'Average per request, milliseconds'
    chart: 'Line'
    dims: { x: { name: 'TimeGenerated', type: 'datetime' }, y: [ { name: 'LatencyMs', type: 'real' } ], split: [ { name: 'Env', type: 'string' } ] }
    query: '${modelRequests}\n| summarize LatencyMs = round(avg(todouble(DurationMs)), 0) by bin(TimeGenerated, 1h), Env'
  }
  {
    x: 17, y: 2, w: 9, h: 4
    title: 'Foundry models: usage per environment'
    subtitle: 'Requests, tokens, throttled (429), other errors (4xx and 5xx)'
    chart: ''
    dims: {}
    query: '${modelRequests}\n| summarize Requests = count(), InputTokens = sum(tolong(p.promptTokens)), OutputTokens = sum(tolong(p.completionTokens)), Throttled = countif(Status == 429), Errors = countif(Status >= 400 and Status != 429) by Env\n| order by Env asc'
  }
  // Foundry agents
  {
    x: 3, y: 6, w: 7, h: 4
    title: 'Foundry agents: calls per environment'
    subtitle: 'Requests to the agents account, per hour'
    chart: 'StackedColumn'
    dims: { x: { name: 'TimeGenerated', type: 'datetime' }, y: [ { name: 'Calls', type: 'long' } ], split: [ { name: 'Env', type: 'string' } ] }
    query: '${agentRequests}\n| summarize Calls = count() by bin(TimeGenerated, 1h), Env'
  }
  {
    x: 10, y: 6, w: 7, h: 4
    title: 'Foundry agents: calls, errors and latency'
    subtitle: 'Per environment'
    chart: ''
    dims: {}
    query: '${agentRequests}\n| summarize Calls = count(), Errors = countif(Status >= 400), AvgLatencyMs = round(avg(todouble(DurationMs)), 0) by Env\n| order by Env asc'
  }
  // AI Gateway (model and tool calls only: the public endpoint also receives anonymous internet probes)
  {
    x: 3, y: 10, w: 7, h: 4
    title: 'AI Gateway: calls by outcome'
    subtitle: 'Model and MCP tool calls, per hour (HTTP status)'
    chart: 'StackedColumn'
    dims: { x: { name: 'TimeGenerated', type: 'datetime' }, y: [ { name: 'Calls', type: 'long' } ], split: [ { name: 'Outcome', type: 'string' } ] }
    query: 'OTelSpans\n| where Kind == "Server" and Name startswith "POST /default/"\n| extend Outcome = tostring(Attributes["http.response.status_code"])\n| summarize Calls = count() by bin(TimeGenerated, 1h), Outcome'
  }
  {
    x: 10, y: 10, w: 8, h: 4
    title: 'AI Gateway: calls per alias'
    subtitle: 'Rejected = 401, 403 or 429; P95 = gateway latency'
    chart: ''
    dims: {}
    query: 'OTelSpans\n| where Kind == "Server" and Name startswith "POST /default/models"\n| extend Alias = tostring(Attributes["gen_ai.request.model"]), Status = toint(Attributes["http.response.status_code"])\n| summarize Calls = count(), Succeeded = countif(Status between (200 .. 299)), Rejected = countif(Status in (401, 403, 429)), P95Ms = round(percentile(DurationMs, 95), 0) by Alias = iff(isempty(Alias), "(no token)", Alias)\n| order by Calls desc'
  }
  {
    x: 18, y: 10, w: 8, h: 4
    title: 'AI Gateway: top callers'
    subtitle: 'Microsoft Entra object ID and app ID'
    chart: ''
    dims: {}
    query: 'OTelSpans\n| where Kind == "Server" and Name startswith "POST /default/"\n| extend Caller = tostring(Attributes["azure.ai_gateway.identity.claims.oid"]), App = tostring(Attributes["azure.ai_gateway.identity.claims.azp"]), Status = toint(Attributes["http.response.status_code"])\n| where isnotempty(Caller)\n| summarize Calls = count(), Rejected = countif(Status in (401, 403, 429)) by Caller, App\n| top 10 by Calls'
  }
  {
    x: 3, y: 14, w: 7, h: 3
    title: 'AI Gateway: MCP tool calls'
    subtitle: 'Per tool server and outcome'
    chart: ''
    dims: {}
    query: 'OTelSpans\n| where Kind == "Server" and Name startswith "POST /default/toolservers/"\n| extend Server = extract(@"toolservers/([^/]+)", 1, Name), Outcome = tostring(Attributes["http.response.status_code"])\n| summarize Calls = count() by Server, Outcome\n| order by Calls desc'
  }
  {
    x: 10, y: 14, w: 16, h: 3
    title: 'AI Gateway: model that answered, per alias'
    subtitle: 'With chat-auto, model router picks the model per prompt; on other aliases it shows failover'
    chart: ''
    dims: {}
    query: 'OTelSpans\n| where Kind == "Client" and isnotempty(tostring(Attributes["gen_ai.response.model"]))\n| project TraceId, Model = replace_regex(tostring(Attributes["gen_ai.response.model"]), @"-\\d{4}-\\d{2}-\\d{2}$", "")\n| join kind=inner (OTelSpans | where Kind == "Server" and Name startswith "POST /default/models" | project TraceId, Alias = tostring(Attributes["gen_ai.request.model"])) on TraceId\n| summarize Calls = count() by Alias, Model\n| order by Alias asc, Calls desc'
  }
  // Firewall
  {
    x: 3, y: 17, w: 7, h: 4
    title: 'Firewall: allowed and denied'
    subtitle: 'Application and network rules, per hour'
    chart: 'StackedColumn'
    dims: { x: { name: 'TimeGenerated', type: 'datetime' }, y: [ { name: 'Connections', type: 'long' } ], split: [ { name: 'Action', type: 'string' } ] }
    query: 'union AZFWApplicationRule, AZFWNetworkRule\n| summarize Connections = count() by bin(TimeGenerated, 1h), Action'
  }
  {
    x: 10, y: 17, w: 8, h: 4
    title: 'Firewall: denied from the AI Gateway subnet'
    subtitle: 'Should be empty: a row here means the gateway is missing a dependency'
    chart: ''
    dims: {}
    query: 'union AZFWApplicationRule, AZFWNetworkRule\n| where Action == "Deny" and ipv4_is_in_any_range(SourceIp, ${gatewayRanges})\n| summarize Denied = count(), Last = max(TimeGenerated) by SourceIp, Destination = coalesce(Fqdn, DestinationIp), DestinationPort\n| order by Denied desc'
  }
  {
    x: 18, y: 17, w: 8, h: 4
    title: 'Firewall: top denied destinations'
    subtitle: 'All sources'
    chart: ''
    dims: {}
    query: 'union AZFWApplicationRule, AZFWNetworkRule\n| where Action == "Deny"\n| summarize Denied = count() by SourceIp, Destination = coalesce(Fqdn, DestinationIp), DestinationPort\n| top 10 by Denied'
  }
]

// Row labels and the header
var labels = [
  { y: 0, h: 2, w: 26, x: 0, md: '## AI Landing Zone - Monitoring\nFoundry (models and agents), the AI Gateway and the Azure Firewall, from the landing zone Log Analytics workspace. Data arrives 2 to 5 minutes after the calls. For drill-down, open **Monitor > Workbooks > AI Landing Zone**.' }
  { y: 2, h: 4, w: 3, x: 0, md: '### Foundry models\nOne models account per environment. Only the AI Gateway calls it.' }
  { y: 6, h: 4, w: 3, x: 0, md: '### Foundry agents\nThe agents account of each environment. Agent run traces: Foundry portal > Tracing.' }
  { y: 10, h: 7, w: 3, x: 0, md: '### AI Gateway\nEvery model and tool call: who, which alias, outcome, latency.' }
  { y: 17, h: 4, w: 3, x: 0, md: '### Firewall\nEgress from the spokes and the AI Gateway subnet.' }
]

var markdownParts = [for l in labels: {
  position: { x: l.x, y: l.y, colSpan: l.w, rowSpan: l.h }
  metadata: {
    type: 'Extension/HubsExtension/PartType/MarkdownPart'
    inputs: []
    settings: { content: { settings: { content: l.md, title: '', subtitle: '', markdownSource: 1 } } }
  }
}]

var logParts = [for (t, i) in tiles: {
  position: { x: t.x, y: t.y, colSpan: t.w, rowSpan: t.h }
  metadata: {
    type: 'Extension/Microsoft_OperationsManagementSuite_Workspace/PartType/LogsDashboardPart'
    inputs: concat([
      { name: 'resourceTypeMode', isOptional: true, value: 'workspace' }
      { name: 'ComponentId', isOptional: true, value: logAnalyticsWorkspaceId }
      { name: 'Scope', isOptional: true, value: { resourceIds: [ logAnalyticsWorkspaceId ] } }
      { name: 'PartId', isOptional: true, value: guid(dashboardName, 'tile', string(i)) }
      { name: 'Version', isOptional: true, value: '2.0' }
      { name: 'TimeRange', isOptional: true, value: 'P1D' }
      { name: 'DashboardId', isOptional: true }
      { name: 'DraftRequestParameters', isOptional: true }
      { name: 'Query', isOptional: true, value: t.query }
      { name: 'ControlType', isOptional: true, value: empty(t.chart) ? 'AnalyticsGrid' : 'FrameControlChart' }
      { name: 'PartTitle', isOptional: true, value: t.title }
      { name: 'PartSubTitle', isOptional: true, value: t.subtitle }
      { name: 'IsQueryContainTimeRange', isOptional: true, value: false }
    ], empty(t.chart) ? [] : [
      { name: 'SpecificChart', isOptional: true, value: t.chart }
      { name: 'Dimensions', isOptional: true, value: { xAxis: t.dims.x, yAxis: t.dims.y, splitBy: t.dims.split, aggregation: 'Sum' } }
      { name: 'LegendOptions', isOptional: true, value: { isEnabled: true, position: 'Bottom' } }
    ])
    settings: {}
  }
}]

resource dashboard 'Microsoft.Portal/dashboards@2020-09-01-preview' = {
  name: dashboardName
  location: location
  tags: union(tags, { 'hidden-title': 'AI Landing Zone - Monitoring' })
  properties: {
    lenses: [
      {
        order: 0
        parts: concat(markdownParts, logParts)
      }
    ]
    metadata: {
      model: {
        timeRange: {
          value: { relative: { duration: 24, timeUnit: 1 } }
          type: 'MsPortalFx.Composition.Configuration.ValueTypes.TimeRange'
        }
        filterLocale: { value: 'en-us' }
        filters: {
          value: {
            MsPortalFx_TimeRange: {
              model: { format: 'utc', granularity: 'auto', relative: '24h' }
              displayCache: { name: 'UTC Time', value: 'Past 24 hours' }
              filteredPartIds: []
            }
          }
        }
      }
    }
  }
}

output dashboardId string = dashboard.id
output dashboardName string = dashboard.name
