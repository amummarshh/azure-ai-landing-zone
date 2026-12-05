// Workbooks and alerts of the landing zone (see infra/layers/insights.bicep).
targetScope = 'resourceGroup'

param location string = resourceGroup().location
param logAnalyticsWorkspaceId string
param gatewayAppInsightsId string
param actionGroupId string
param gatewaySubnetRanges string[] = []
param modelsAccountIds string[] = []

@description('Start of every alert name: the workload (scripts/lib/Layers.ps1), so two landing zones never share alert names.')
param alertPrefix string = 'ailz'
param tags object = {}

var workbooks = [
  {
    key: 'gateway'
    displayName: 'AI Landing Zone - AI Gateway'
    json: replace(replace(loadTextContent('workbooks/gateway.json'), '__APPINSIGHTS_ID__', gatewayAppInsightsId), '__WORKSPACE_ID__', logAnalyticsWorkspaceId)
  }
  {
    key: 'models'
    displayName: 'AI Landing Zone - Foundry models'
    json: replace(loadTextContent('workbooks/models.json'), '__WORKSPACE_ID__', logAnalyticsWorkspaceId)
  }
  {
    key: 'network'
    displayName: 'AI Landing Zone - Network and firewall'
    json: replace(replace(loadTextContent('workbooks/network.json'), '__WORKSPACE_ID__', logAnalyticsWorkspaceId), '__GATEWAY_SUBNETS__', string(gatewaySubnetRanges))
  }
]

resource workbookResources 'Microsoft.Insights/workbooks@2023-06-01' = [for w in workbooks: {
  name: guid(resourceGroup().id, 'ailz-workbook', w.key)
  location: location
  tags: tags
  kind: 'shared'
  properties: {
    displayName: w.displayName
    category: 'workbook'
    sourceId: logAnalyticsWorkspaceId
    serializedData: w.json
  }
}]

// ---- Alerts ------------------------------------------------------------------------------------------------------

resource firewallDenies 'Microsoft.Insights/scheduledQueryRules@2023-03-15-preview' = if (!empty(gatewaySubnetRanges)) {
  name: '${alertPrefix}-firewall-denies-ai-gateway'
  location: location
  tags: tags
  properties: {
    displayName: 'AI Landing Zone: firewall denied traffic from the AI Gateway subnet'
    description: 'The AI Gateway needs this traffic (for example TCP 6380 for token-limit counters). See docs/06-monitor.md.'
    severity: 1
    enabled: true
    scopes: [
      logAnalyticsWorkspaceId
    ]
    evaluationFrequency: 'PT15M'
    windowSize: 'PT15M'
    criteria: {
      allOf: [
        {
          query: 'let gatewaySubnets = dynamic(${string(gatewaySubnetRanges)});\nunion isfuzzy=true AZFWNetworkRule, AZFWApplicationRule\n| where Action == "Deny" and ipv4_is_in_any_range(SourceIp, gatewaySubnets)\n| summarize Denied = count() by Destination = coalesce(Fqdn, DestinationIp), DestinationPort'
          timeAggregation: 'Total'
          metricMeasureColumn: 'Denied'
          dimensions: [
            { name: 'Destination', operator: 'Include', values: [ '*' ] }
            { name: 'DestinationPort', operator: 'Include', values: [ '*' ] }
          ]
          operator: 'GreaterThan'
          threshold: 0
          failingPeriods: {
            numberOfEvaluationPeriods: 1
            minFailingPeriodsToAlert: 1
          }
        }
      ]
    }
    actions: {
      actionGroups: [
        actionGroupId
      ]
    }
  }
}

resource gatewayRejections 'Microsoft.Insights/scheduledQueryRules@2023-03-15-preview' = {
  name: '${alertPrefix}-ai-gateway-rejections'
  location: location
  tags: tags
  properties: {
    displayName: 'AI Landing Zone: many AI Gateway calls rejected by limits or budgets'
    description: 'More than 50 calls in 15 minutes got 429 (token or request limit) or 403 (budget or access). A caller may be looping, or limits are too low. See docs/06-monitor.md.'
    severity: 3
    enabled: true
    scopes: [
      logAnalyticsWorkspaceId
    ]
    evaluationFrequency: 'PT15M'
    windowSize: 'PT15M'
    criteria: {
      allOf: [
        {
          query: 'OTelSpans\n| where Kind == "Server" and Name startswith "POST /default/models"\n| where tostring(Attributes["http.response.status_code"]) in ("429", "403")\n| summarize Rejected = count()'
          timeAggregation: 'Total'
          metricMeasureColumn: 'Rejected'
          operator: 'GreaterThan'
          threshold: 50
          failingPeriods: {
            numberOfEvaluationPeriods: 1
            minFailingPeriodsToAlert: 1
          }
        }
      ]
    }
    actions: {
      actionGroups: [
        actionGroupId
      ]
    }
  }
}

resource throttling 'Microsoft.Insights/metricAlerts@2018-03-01' = [for (id, i) in modelsAccountIds: {
  name: '${alertPrefix}-foundry-throttling-${last(split(id, '/'))}'
  location: 'global'
  tags: tags
  properties: {
    description: 'The models Foundry account returned more than 20 throttled (429) responses in 15 minutes. The gateway fails over, but sustained throttling means capacity is too low.'
    severity: 2
    enabled: true
    scopes: [
      id
    ]
    evaluationFrequency: 'PT5M'
    windowSize: 'PT15M'
    criteria: {
      'odata.type': 'Microsoft.Azure.Monitor.SingleResourceMultipleMetricCriteria'
      allOf: [
        {
          criterionType: 'StaticThresholdCriterion'
          name: 'throttled'
          metricName: 'ModelRequests'
          metricNamespace: 'Microsoft.CognitiveServices/accounts'
          dimensions: [
            { name: 'StatusCode', operator: 'Include', values: [ '429' ] }
          ]
          operator: 'GreaterThan'
          threshold: 20
          timeAggregation: 'Total'
        }
      ]
    }
    actions: [
      { actionGroupId: actionGroupId }
    ]
  }
}]

resource serverErrors 'Microsoft.Insights/metricAlerts@2018-03-01' = [for (id, i) in modelsAccountIds: {
  name: '${alertPrefix}-foundry-server-errors-${last(split(id, '/'))}'
  location: 'global'
  tags: tags
  properties: {
    description: 'The models Foundry account returned server errors in the last 15 minutes.'
    severity: 1
    enabled: true
    scopes: [
      id
    ]
    evaluationFrequency: 'PT5M'
    windowSize: 'PT15M'
    criteria: {
      'odata.type': 'Microsoft.Azure.Monitor.SingleResourceMultipleMetricCriteria'
      allOf: [
        {
          criterionType: 'StaticThresholdCriterion'
          name: 'serverErrors'
          metricName: 'ServerErrors'
          metricNamespace: 'Microsoft.CognitiveServices/accounts'
          operator: 'GreaterThan'
          threshold: 5
          timeAggregation: 'Total'
        }
      ]
    }
    actions: [
      { actionGroupId: actionGroupId }
    ]
  }
}]

resource availability 'Microsoft.Insights/metricAlerts@2018-03-01' = [for (id, i) in modelsAccountIds: {
  name: '${alertPrefix}-foundry-availability-${last(split(id, '/'))}'
  location: 'global'
  tags: tags
  properties: {
    description: 'Model availability of the models Foundry account dropped below 99 %.'
    severity: 2
    enabled: true
    scopes: [
      id
    ]
    evaluationFrequency: 'PT5M'
    windowSize: 'PT15M'
    criteria: {
      'odata.type': 'Microsoft.Azure.Monitor.SingleResourceMultipleMetricCriteria'
      allOf: [
        {
          criterionType: 'StaticThresholdCriterion'
          name: 'availability'
          metricName: 'ModelAvailabilityRate'
          metricNamespace: 'Microsoft.CognitiveServices/accounts'
          operator: 'LessThan'
          threshold: 99
          timeAggregation: 'Average'
        }
      ]
    }
    actions: [
      { actionGroupId: actionGroupId }
    ]
  }
}]

output workbookIds array = [for (w, i) in workbooks: workbookResources[i].id]
