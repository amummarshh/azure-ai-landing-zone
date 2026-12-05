// Layer 5: insights. Deployed last, in the monitoring resource group.
//   Workbooks  AI Gateway, Foundry models, network and firewall (Azure portal > Monitor > Workbooks)
//   Alerts     to the landing zone action group:
//     - firewall denied traffic from the AI Gateway subnet          (severity 1)
//     - Foundry models account returns 429 (throttling)              (severity 2, per environment)
//     - Foundry models account server errors                         (severity 1, per environment)
//     - Foundry model availability below 99 %                        (severity 2, per environment)
//     - AI Gateway: calls rejected for limits or budgets (429/403)   (severity 3)
targetScope = 'subscription'

param location string
param resourceGroupName string
param logAnalyticsWorkspaceId string
param gatewayAppInsightsId string
param actionGroupId string

@description('AI Gateway subnet ranges, for the firewall deny alert.')
param gatewaySubnetRanges string[] = []

@description('Resource IDs of every environment\'s models Foundry account.')
param modelsAccountIds string[] = []

@description('Start of every alert name (the workload).')
param alertPrefix string = 'ailz'

@description('Foundry accounts per environment, for the dashboard: [{ environment, models, agents }].')
param foundryAccounts array = []

@description('Deploy the Azure portal dashboard "AI Landing Zone - Monitoring" (monitoring.dashboard.enabled).')
param deployDashboard bool = true

param dashboardName string = 'dash-ailz'

param tags object = {}

resource rg 'Microsoft.Resources/resourceGroups@2024-03-01' existing = {
  name: resourceGroupName
}

module content '../observability/insights.bicep' = {
  name: 'insights-content'
  scope: rg
  params: {
    alertPrefix: alertPrefix
    location: location
    logAnalyticsWorkspaceId: logAnalyticsWorkspaceId
    gatewayAppInsightsId: gatewayAppInsightsId
    actionGroupId: actionGroupId
    gatewaySubnetRanges: gatewaySubnetRanges
    modelsAccountIds: modelsAccountIds
    tags: tags
  }
}

module dashboard '../observability/dashboard.bicep' = if (deployDashboard) {
  name: 'insights-dashboard'
  scope: rg
  params: {
    location: location
    dashboardName: dashboardName
    logAnalyticsWorkspaceId: logAnalyticsWorkspaceId
    foundryAccounts: foundryAccounts
    gatewaySubnetRanges: gatewaySubnetRanges
    tags: tags
  }
}

output workbookIds array = content.outputs.workbookIds
output dashboardId string = deployDashboard ? dashboard!.outputs.dashboardId : ''
