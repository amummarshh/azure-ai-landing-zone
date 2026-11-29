// Hub VNet, NAT gateway for the DevOps pool subnet, Log Analytics for hub logs, and the central private DNS zones.
targetScope = 'resourceGroup'

param hubName string
param location string = resourceGroup().location
param tags object = {}
param addressSpace string
param subnets {
  firewall: string
  firewallManagement: string
  bastion: string
  devopsPool: string
}
param zoneNames string[]

resource logAnalytics 'Microsoft.OperationalInsights/workspaces@2023-09-01' = {
  name: 'log-${hubName}'
  location: location
  tags: tags
  properties: {
    retentionInDays: 30
    sku: {
      name: 'PerGB2018'
    }
  }
}

resource natPublicIp 'Microsoft.Network/publicIPAddresses@2024-05-01' = {
  name: 'pip-ng-${hubName}'
  location: location
  tags: tags
  sku: {
    name: 'Standard'
  }
  properties: {
    publicIPAllocationMethod: 'Static'
  }
}

resource natGateway 'Microsoft.Network/natGateways@2024-05-01' = {
  name: 'ng-${hubName}'
  location: location
  tags: tags
  sku: {
    name: 'Standard'
  }
  properties: {
    publicIpAddresses: [
      {
        id: natPublicIp.id
      }
    ]
  }
}

resource poolNsg 'Microsoft.Network/networkSecurityGroups@2024-05-01' = {
  name: 'nsg-${hubName}-devops-pool'
  location: location
  tags: tags
  properties: {
    securityRules: []
  }
}

resource vnet 'Microsoft.Network/virtualNetworks@2024-05-01' = {
  name: 'vnet-${hubName}'
  location: location
  tags: tags
  properties: {
    addressSpace: {
      addressPrefixes: [
        addressSpace
      ]
    }
    subnets: [
      {
        name: 'AzureFirewallSubnet'
        properties: {
          addressPrefix: subnets.firewall
        }
      }
      {
        name: 'AzureFirewallManagementSubnet'
        properties: {
          addressPrefix: subnets.firewallManagement
        }
      }
      {
        name: 'AzureBastionSubnet'
        properties: {
          addressPrefix: subnets.bastion
        }
      }
      {
        name: 'snet-devops-pool'
        properties: {
          addressPrefix: subnets.devopsPool
          natGateway: {
            id: natGateway.id
          }
          networkSecurityGroup: {
            id: poolNsg.id
          }
          defaultOutboundAccess: false
          delegations: [
            {
              name: 'Microsoft.DevOpsInfrastructure.pools'
              properties: {
                serviceName: 'Microsoft.DevOpsInfrastructure/pools'
              }
            }
          ]
        }
      }
    ]
  }
}

resource zones 'Microsoft.Network/privateDnsZones@2024-06-01' = [for zone in zoneNames: {
  name: zone
  location: 'global'
  tags: tags
}]

resource zoneLinks 'Microsoft.Network/privateDnsZones/virtualNetworkLinks@2024-06-01' = [for (zone, i) in zoneNames: {
  parent: zones[i]
  name: 'link-${vnet.name}'
  location: 'global'
  properties: {
    registrationEnabled: false
    virtualNetwork: {
      id: vnet.id
    }
  }
}]

output vnetId string = vnet.id
output firewallSubnetId string = '${vnet.id}/subnets/AzureFirewallSubnet'
output firewallManagementSubnetId string = '${vnet.id}/subnets/AzureFirewallManagementSubnet'
output bastionSubnetId string = '${vnet.id}/subnets/AzureBastionSubnet'
output devopsPoolSubnetId string = '${vnet.id}/subnets/snet-devops-pool'
output logAnalyticsWorkspaceId string = logAnalytics.id
output natPublicIp string = natPublicIp.properties.ipAddress
