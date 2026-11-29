// Azure Bastion for RDP to the jumpbox without public IPs on VMs. Basic reaches VMs in peered VNets, so one Bastion
// in the hub serves every spoke. Standard adds native client (az network bastion rdp) and tunneling.
targetScope = 'resourceGroup'

@description('Bastion name.')
param bastionName string

@description('Region.')
param location string = resourceGroup().location

@description('Tags.')
param tags object = {}

@description('Resource ID of AzureBastionSubnet.')
param bastionSubnetId string

@allowed([
  'Basic'
  'Standard'
])
@description('Bastion SKU.')
param skuName string = 'Basic'

resource publicIp 'Microsoft.Network/publicIPAddresses@2024-05-01' = {
  name: 'pip-${bastionName}'
  location: location
  tags: tags
  sku: {
    name: 'Standard'
  }
  properties: {
    publicIPAllocationMethod: 'Static'
  }
}

resource bastion 'Microsoft.Network/bastionHosts@2024-05-01' = {
  name: bastionName
  location: location
  tags: tags
  sku: {
    name: skuName
  }
  properties: {
    enableTunneling: skuName == 'Standard'
    ipConfigurations: [
      {
        name: 'ipconfig'
        properties: {
          subnet: {
            id: bastionSubnetId
          }
          publicIPAddress: {
            id: publicIp.id
          }
        }
      }
    ]
  }
}

output bastionId string = bastion.id
