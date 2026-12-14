// Azure Firewall with a firewall policy that controls egress from the landing zone subnets. Used by the spoke in
// standalone mode and by layers/connectivity.bicep for the hub. Basic is enough for dev; use Standard or Premium in
// production. The firewall always takes the .4 address of AzureFirewallSubnet.
targetScope = 'resourceGroup'

@description('Firewall name.')
param firewallName string

@description('Region.')
param location string = resourceGroup().location

@description('Tags.')
param tags object = {}

@description('Firewall SKU tier. Basic needs AzureFirewallManagementSubnet.')
@allowed([
  'Basic'
  'Standard'
  'Premium'
])
param skuTier string = 'Basic'

@description('Resource ID of AzureFirewallSubnet.')
param firewallSubnetId string

@description('Resource ID of AzureFirewallManagementSubnet. Required for Basic.')
param managementSubnetId string = ''

@description('Source address ranges allowed to go out through the firewall, for example the spoke address spaces.')
param sourceAddressRanges string[]

@description('Service tags the sources may reach on TCP 443. AzureCloud is every Azure public IP address, which makes the FQDN list below mostly moot for anything hosted in Azure; see firewall.azureServiceTags in config/landing-zone.example.yaml for a narrower list.')
@minLength(1)
param allowedServiceTags string[] = [
  'AzureCloud'
  'AzureActiveDirectory'
  'AzureFrontDoor.FirstParty'
]

@description('FQDNs the sources may reach on HTTPS. Keep this list short in production.')
param allowedFqdns string[] = [
  'learn.microsoft.com'
  '*.ai.gateway.azure.com'
  'mcr.microsoft.com'
  '*.data.mcr.microsoft.com'
  // Container Apps environments with workload profiles: their nodes download these when they start, scale out or
  // are upgraded (Container Apps and AKS required outbound list). Denied, the nodes retry every few minutes.
  'packages.aks.azure.com'
  'acs-mirror.azureedge.net'
  'login.microsoftonline.com'
  'misecfg.msidentity.com'
  'management.azure.com'
  'aka.ms'
  'go.microsoft.com'
  '*.windowsupdate.com'
  '*.update.microsoft.com'
  '*.delivery.mp.microsoft.com'
  'github.com'
  'objects.githubusercontent.com'
  'release-assets.githubusercontent.com'
  'www.powershellgallery.com'
  'psg-prod-eastus.azureedge.net'
  'azcliprod.blob.core.windows.net'
  'pypi.org'
  'files.pythonhosted.org'
]

@description('AI Gateway private routing subnets. Only they may reach AzureCloud on TCP 6380 (managed Redis of the gateway). Empty adds no such rule.')
param gatewaySourceRanges string[] = []

@description('Jumpbox subnet ranges that may browse the Azure and Foundry portals. Workload subnets never get this access.')
param adminBrowsingSourceRanges string[] = []

@description('Let the jumpbox subnets browse any website on HTTP/HTTPS (config: firewall.jumpboxInternetAccess). The workload subnets keep their allow-list.')
param jumpboxInternetAccess bool = true

@description('Domains the jumpbox needs for the Azure portal, the Foundry portal, Microsoft sign-in and certificate checks.')
param adminBrowsingFqdns string[] = [
  'ai.azure.com'
  '*.ai.azure.com'
  'portal.azure.com'
  '*.portal.azure.com'
  '*.portal.azure.net'
  '*.azure.com'
  '*.azure.net'
  '*.azureedge.net'
  '*.windows.net'
  '*.microsoftonline.com'
  '*.microsoftonline-p.com'
  '*.msauth.net'
  '*.msftauth.net'
  '*.live.com'
  'clientconfig.passport.net'
  'graph.microsoft.com'
  '*.microsoft.com'
  '*.digicert.com'
  '*.msecnd.net'
]

@description('East-west allow rules: objects with name, sourceAddresses, destinationAddresses and destinationPorts.')
param lateralRules array = []

@description('Translate the source address of all network-rule traffic, including to private addresses. By default the firewall keeps the original source for private destinations; across two VNets that are only peered to the hub, the reply then has no route back and is dropped.')
param snatPrivateTraffic bool = false

@description('Resource ID of a Log Analytics workspace for firewall logs. Empty skips diagnostics.')
param logAnalyticsWorkspaceId string = ''

var isBasic = skuTier == 'Basic'

resource publicIp 'Microsoft.Network/publicIPAddresses@2024-05-01' = {
  name: 'pip-${firewallName}'
  location: location
  tags: tags
  sku: {
    name: 'Standard'
  }
  zones: [
    '1'
    '2'
    '3'
  ]
  properties: {
    publicIPAllocationMethod: 'Static'
  }
}

resource managementPublicIp 'Microsoft.Network/publicIPAddresses@2024-05-01' = if (isBasic) {
  name: 'pip-${firewallName}-mgmt'
  location: location
  tags: tags
  sku: {
    name: 'Standard'
  }
  zones: [
    '1'
    '2'
    '3'
  ]
  properties: {
    publicIPAllocationMethod: 'Static'
  }
}

resource policy 'Microsoft.Network/firewallPolicies@2024-05-01' = {
  name: 'afwp-${firewallName}'
  location: location
  tags: tags
  properties: union({
    sku: {
      tier: skuTier
    }
    threatIntelMode: isBasic ? 'Alert' : 'Deny'
  }, snatPrivateTraffic ? {
    // 255.255.255.255/32 means: always translate, whatever the destination.
    snat: {
      privateRanges: [
        '255.255.255.255/32'
      ]
    }
  } : {})
}

resource ruleCollectionGroup 'Microsoft.Network/firewallPolicies/ruleCollectionGroups@2024-05-01' = {
  parent: policy
  name: 'landing-zone-egress'
  properties: {
    priority: 200
    ruleCollections: concat([
      {
        ruleCollectionType: 'FirewallPolicyFilterRuleCollection'
        name: 'azure-services'
        priority: 100
        action: {
          type: 'Allow'
        }
        rules: concat([
          {
            ruleType: 'NetworkRule'
            name: 'azure-service-tags-https'
            ipProtocols: [
              'TCP'
            ]
            sourceAddresses: sourceAddressRanges
            destinationAddresses: allowedServiceTags
            destinationPorts: [
              '443'
            ]
          }
        ], empty(gatewaySourceRanges) ? [] : [
          {
            // AI Gateway with private routing sends all outbound traffic through this firewall. Its policy engine keeps
            // token-limit counters in a managed Azure Cache for Redis on TCP 6380 (TLS); without this rule, token
            // limits never return 429. Only the gateway subnets need it, so no other workload can reach Redis caches.
            ruleType: 'NetworkRule'
            name: 'aigw-managed-redis'
            ipProtocols: [
              'TCP'
            ]
            sourceAddresses: gatewaySourceRanges
            destinationAddresses: [
              'AzureCloud'
            ]
            destinationPorts: [
              '6380'
            ]
          }
        ], [
          {
            ruleType: 'NetworkRule'
            name: 'ntp'
            ipProtocols: [
              'UDP'
            ]
            sourceAddresses: sourceAddressRanges
            destinationAddresses: [
              '*'
            ]
            destinationPorts: [
              '123'
            ]
          }
          {
            ruleType: 'NetworkRule'
            name: 'kms'
            ipProtocols: [
              'TCP'
            ]
            sourceAddresses: sourceAddressRanges
            destinationFqdns: []
            destinationAddresses: [
              '20.118.99.224'
              '40.83.235.53'
              '23.102.135.246'
            ]
            destinationPorts: [
              '1688'
            ]
          }
        ])
      }
      {
        ruleCollectionType: 'FirewallPolicyFilterRuleCollection'
        name: 'allowed-fqdns'
        priority: 200
        action: {
          type: 'Allow'
        }
        rules: [
          {
            ruleType: 'ApplicationRule'
            name: 'https-allow-list'
            protocols: [
              {
                protocolType: 'Https'
                port: 443
              }
              {
                protocolType: 'Http'
                port: 80
              }
            ]
            sourceAddresses: sourceAddressRanges
            targetFqdns: allowedFqdns
          }
        ]
      }
    ], empty(adminBrowsingSourceRanges) ? [] : [
      {
        ruleCollectionType: 'FirewallPolicyFilterRuleCollection'
        name: 'jumpbox-portal-browsing'
        priority: 300
        action: {
          type: 'Allow'
        }
        rules: concat([
          {
            ruleType: 'ApplicationRule'
            name: 'azure-and-foundry-portals'
            protocols: [
              {
                protocolType: 'Https'
                port: 443
              }
              {
                protocolType: 'Http'
                port: 80
              }
            ]
            sourceAddresses: adminBrowsingSourceRanges
            targetFqdns: adminBrowsingFqdns
          }
        ], jumpboxInternetAccess ? [
          {
            // Engineers on the jumpbox install tools and read documentation. Only the jumpbox subnets, only web
            // traffic, and every call is still logged (AZFWApplicationRule). The workload subnets never get it.
            ruleType: 'ApplicationRule'
            name: 'jumpbox-web-browsing'
            protocols: [
              {
                protocolType: 'Https'
                port: 443
              }
              {
                protocolType: 'Http'
                port: 80
              }
            ]
            sourceAddresses: adminBrowsingSourceRanges
            targetFqdns: [
              '*'
            ]
          }
        ] : [])
      }
    ], empty(lateralRules) ? [] : [
      {
        // East-west traffic that crosses the hub: the jumpbox reaching every spoke, and a shared AI Gateway reaching
        // each environment's Foundry private endpoint.
        // Priorities follow the order Azure Firewall really processes rules in (network before application), or the
        // portal reports "Invalid rule priority": network collections 100-199, application collections 200 and up.
        ruleCollectionType: 'FirewallPolicyFilterRuleCollection'
        name: 'east-west'
        priority: 150
        action: {
          type: 'Allow'
        }
        rules: map(lateralRules, r => {
          ruleType: 'NetworkRule'
          name: r.name
          ipProtocols: [
            'TCP'
          ]
          sourceAddresses: r.sourceAddresses
          destinationAddresses: r.destinationAddresses
          destinationPorts: r.destinationPorts
        })
      }
    ])
  }
}

resource firewall 'Microsoft.Network/azureFirewalls@2024-05-01' = {
  name: firewallName
  location: location
  tags: tags
  zones: [
    '1'
    '2'
    '3'
  ]
  dependsOn: [
    ruleCollectionGroup
  ]
  properties: {
    sku: {
      name: 'AZFW_VNet'
      tier: skuTier
    }
    firewallPolicy: {
      id: policy.id
    }
    ipConfigurations: [
      {
        name: 'ipconfig'
        properties: {
          subnet: {
            id: firewallSubnetId
          }
          publicIPAddress: {
            id: publicIp.id
          }
        }
      }
    ]
    managementIpConfiguration: isBasic
      ? {
          name: 'mgmt-ipconfig'
          properties: {
            subnet: {
              id: managementSubnetId
            }
            publicIPAddress: {
              id: managementPublicIp.id
            }
          }
        }
      : null
  }
}

resource diagnostics 'Microsoft.Insights/diagnosticSettings@2021-05-01-preview' = if (!empty(logAnalyticsWorkspaceId)) {
  name: 'to-log-analytics'
  scope: firewall
  properties: {
    workspaceId: logAnalyticsWorkspaceId
    logAnalyticsDestinationType: 'Dedicated'
    // The structured AZFW* tables only (the workbooks and dashboard query these). allLogs would also turn on the
    // legacy AzureDiagnostics categories, storing every rule hit twice, and the costly flow trace logs.
    logs: [for category in [
      'AZFWNetworkRule'
      'AZFWApplicationRule'
      'AZFWNatRule'
      'AZFWThreatIntel'
      'AZFWIdpsSignature'
      'AZFWDnsQuery'
      'AZFWFqdnResolveFailure'
    ]: {
      category: category
      enabled: true
    }]
  }
}

output firewallId string = firewall.id
output firewallPrivateIp string = firewall.properties.ipConfigurations[0].properties.privateIPAddress
output firewallPublicIp string = publicIp.properties.ipAddress
