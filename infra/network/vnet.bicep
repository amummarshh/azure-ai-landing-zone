// Spoke virtual network for the landing zone. The subnet layout is carved from one address space with cidrSubnet(),
// so engineers only pick the space (default 10.10.0.0/21):
//
//   snet-agent                     /24  #0   Foundry Agent Service network injection (Microsoft.App/environments)
//   snet-aigw                      /24  #1   AI Gateway private routing, outbound (Microsoft.App/environments)
//   snet-pe                        /24  #2   Private endpoints
//   snet-apps                      /24  #3   Container Apps environment for workloads (Microsoft.App/environments)
//   AzureFirewallSubnet            /26  #16  standalone only
//   AzureFirewallManagementSubnet  /26  #17  standalone only (Basic firewall)
//   AzureBastionSubnet             /26  #18  standalone only
//   snet-jumpbox                   /27  #38  jumpbox VM
//
// Every workload subnet sends 0.0.0.0/0 to a firewall: the hub firewall in hubSpoke mode, the spoke firewall in
// standalone mode. Subnets are private (no default outbound access).
targetScope = 'resourceGroup'

@description('Virtual network name.')
param vnetName string

@description('Region.')
param location string = resourceGroup().location

@description('Tags.')
param tags object = {}

@description('Address space of the spoke. Must be a /21 or larger and must not overlap the hub or your network.')
param addressSpace string

@description('standalone adds firewall and Bastion subnets to the spoke. hubSpoke uses the hub for both.')
@allowed([
  'standalone'
  'hubSpoke'
])
param networkMode string

@description('Private IP of the firewall that workload subnets route to. In standalone mode, pass cidrHost of the AzureFirewallSubnet with index 3.')
param firewallPrivateIp string

@description('Custom DNS servers for the VNet. Empty uses Azure DNS, which resolves the linked private DNS zones.')
param dnsServers string[] = []

@description('hubSpoke: address prefix of the hub AzureBastionSubnet, the only source allowed to RDP to the jumpbox. Empty (a hub whose layout the landing zone does not know) allows RDP from VirtualNetwork. Standalone always uses the Bastion subnet of the spoke.')
param hubBastionSubnetPrefix string = ''

@description('Other sources that may RDP to the jumpbox: the jumpbox subnets of every environment, which the hub firewall lets reach every spoke (rule jumpbox-to-spokes).')
param jumpboxSubnetRanges string[] = []

var isStandalone = networkMode == 'standalone'

var subnetPrefixes = {
  agent: cidrSubnet(addressSpace, 24, 0)
  aigw: cidrSubnet(addressSpace, 24, 1)
  pe: cidrSubnet(addressSpace, 24, 2)
  apps: cidrSubnet(addressSpace, 24, 3)
  firewall: cidrSubnet(addressSpace, 26, 16)
  firewallManagement: cidrSubnet(addressSpace, 26, 17)
  bastion: cidrSubnet(addressSpace, 26, 18)
  jumpbox: cidrSubnet(addressSpace, 27, 38)
}

var appEnvironmentsDelegation = [
  {
    name: 'Microsoft.App.environments'
    properties: {
      serviceName: 'Microsoft.App/environments'
    }
  }
]

// Where RDP to the jumpbox may come from: Bastion, and the other jumpboxes. VirtualNetwork would also cover every
// peered VNet and, with the 0.0.0.0/0 route, every address, so it is only the fallback when the Bastion subnet is
// unknown.
var bastionSource = isStandalone ? subnetPrefixes.bastion : (empty(hubBastionSubnetPrefix) ? 'VirtualNetwork' : hubBastionSubnetPrefix)
var rdpSources = bastionSource == 'VirtualNetwork' ? [] : union([ bastionSource ], jumpboxSubnetRanges)
var jumpboxRules = concat(
  [
    {
      name: 'Allow-Bastion-RDP'
      properties: union({
        priority: 100
        direction: 'Inbound'
        access: 'Allow'
        protocol: 'Tcp'
        sourcePortRange: '*'
        destinationAddressPrefix: '*'
        destinationPortRange: '3389'
      }, empty(rdpSources) ? { sourceAddressPrefix: 'VirtualNetwork' } : { sourceAddressPrefixes: rdpSources })
    }
  ],
  empty(rdpSources)
    ? []
    : [
        {
          // The default AllowVnetInBound rule would otherwise let any host in the spoke or a peered VNet connect.
          name: 'Deny-Other-RDP'
          properties: {
            priority: 4000
            direction: 'Inbound'
            access: 'Deny'
            protocol: 'Tcp'
            sourceAddressPrefix: '*'
            sourcePortRange: '*'
            destinationAddressPrefix: '*'
            destinationPortRange: '3389'
          }
        }
      ]
)

// One NSG per workload subnet. The default rules allow VNet-internal traffic and block inbound from the internet.
var nsgSubnets = [
  'agent'
  'aigw'
  'pe'
  'apps'
  'jumpbox'
]

resource nsgs 'Microsoft.Network/networkSecurityGroups@2024-05-01' = [for s in nsgSubnets: {
  name: 'nsg-${vnetName}-${s}'
  location: location
  tags: tags
  properties: {
    securityRules: s == 'jumpbox' ? jumpboxRules : []
  }
}]

resource routeTable 'Microsoft.Network/routeTables@2024-05-01' = {
  name: 'rt-${vnetName}'
  location: location
  tags: tags
  properties: {
    disableBgpRoutePropagation: true
    routes: [
      {
        name: 'default-to-firewall'
        properties: {
          addressPrefix: '0.0.0.0/0'
          nextHopType: 'VirtualAppliance'
          nextHopIpAddress: firewallPrivateIp
        }
      }
    ]
  }
}

var workloadSubnets = [
  {
    name: 'snet-agent'
    properties: {
      addressPrefix: subnetPrefixes.agent
      networkSecurityGroup: { id: nsgs[0].id }
      routeTable: { id: routeTable.id }
      delegations: appEnvironmentsDelegation
      defaultOutboundAccess: false
    }
  }
  {
    name: 'snet-aigw'
    properties: {
      addressPrefix: subnetPrefixes.aigw
      networkSecurityGroup: { id: nsgs[1].id }
      routeTable: { id: routeTable.id }
      delegations: appEnvironmentsDelegation
      defaultOutboundAccess: false
    }
  }
  {
    name: 'snet-pe'
    properties: {
      addressPrefix: subnetPrefixes.pe
      networkSecurityGroup: { id: nsgs[2].id }
      privateEndpointNetworkPolicies: 'Enabled'
      defaultOutboundAccess: false
    }
  }
  {
    name: 'snet-apps'
    properties: {
      addressPrefix: subnetPrefixes.apps
      networkSecurityGroup: { id: nsgs[3].id }
      routeTable: { id: routeTable.id }
      delegations: appEnvironmentsDelegation
      defaultOutboundAccess: false
    }
  }
  {
    name: 'snet-jumpbox'
    properties: {
      addressPrefix: subnetPrefixes.jumpbox
      networkSecurityGroup: { id: nsgs[4].id }
      routeTable: { id: routeTable.id }
      defaultOutboundAccess: false
    }
  }
]

var edgeSubnets = isStandalone
  ? [
      {
        name: 'AzureFirewallSubnet'
        properties: {
          addressPrefix: subnetPrefixes.firewall
        }
      }
      {
        name: 'AzureFirewallManagementSubnet'
        properties: {
          addressPrefix: subnetPrefixes.firewallManagement
        }
      }
      {
        name: 'AzureBastionSubnet'
        properties: {
          addressPrefix: subnetPrefixes.bastion
        }
      }
    ]
  : []

resource vnet 'Microsoft.Network/virtualNetworks@2024-05-01' = {
  name: vnetName
  location: location
  tags: tags
  properties: {
    addressSpace: {
      addressPrefixes: [
        addressSpace
      ]
    }
    dhcpOptions: empty(dnsServers) ? null : {
      dnsServers: dnsServers
    }
    subnets: concat(workloadSubnets, edgeSubnets)
  }
}

output vnetId string = vnet.id
output vnetName string = vnet.name
output agentSubnetId string = '${vnet.id}/subnets/snet-agent'
output gatewaySubnetId string = '${vnet.id}/subnets/snet-aigw'
output privateEndpointSubnetId string = '${vnet.id}/subnets/snet-pe'
output appsSubnetId string = '${vnet.id}/subnets/snet-apps'
output jumpboxSubnetId string = '${vnet.id}/subnets/snet-jumpbox'
output firewallSubnetId string = isStandalone ? '${vnet.id}/subnets/AzureFirewallSubnet' : ''
output firewallManagementSubnetId string = isStandalone ? '${vnet.id}/subnets/AzureFirewallManagementSubnet' : ''
output bastionSubnetId string = isStandalone ? '${vnet.id}/subnets/AzureBastionSubnet' : ''
output subnetPrefixes object = subnetPrefixes
