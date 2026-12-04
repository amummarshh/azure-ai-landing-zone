// Managed DevOps Pool for the optional Azure Pipelines CI/CD (pipelines/azure-pipelines.yml). Its agents run the
// pipeline's deployment and smoke-test jobs from inside your network, so they reach the private endpoints of every
// spoke peered to the hub.
//
// Needs:
//   - an Azure DevOps organization; the identity that deploys this file must be an organization administrator (or
//     have pool creation rights), because the pool registers itself as an agent pool there
//   - a subnet for the agents, for example snet-devops-pool in the hub, delegated to Microsoft.DevOpsInfrastructure/pools
//     and routed through the hub firewall. The landing zone does not create it.
//
// scripts/optional/Initialize-AzureDevOps.ps1 deploys this file. By hand:
//   az deployment group create --subscription <sub> -g <subnet resource group> -f bootstrap/devops-pool.bicep \
//     --parameters organizationUrl=https://dev.azure.com/<org> subnetId=<subnet id> devOpsInfrastructurePrincipalId=<object-id>
targetScope = 'resourceGroup'

@description('Region.')
param location string = resourceGroup().location

@description('Azure DevOps organization URL, https://dev.azure.com/<org>.')
param organizationUrl string

@description('Azure DevOps project names that may use the pool. Empty allows every project.')
param projectNames string[] = []

@description('Pool name. It is also the agent pool name in Azure DevOps, which the pipeline references.')
param poolName string = 'mdp-ailz'

@description('Resource ID of the agent subnet, delegated to Microsoft.DevOpsInfrastructure/pools.')
param subnetId string

@description('Object ID of the DevOpsInfrastructure service principal (app ID 31687f79-5e43-4c1e-8c63-d9f4bff5cf8b) in your tenant.')
param devOpsInfrastructurePrincipalId string

@description('Agent VM size.')
param agentSku string = 'Standard_D2ads_v6'

@description('Maximum agents running at once. Each one counts against your self-hosted parallel jobs.')
@minValue(1)
param maximumConcurrency int = 1

@description('Tags.')
param tags object = {}

var vnetId = join(take(split(subnetId, '/'), 9), '/')
var networkContributorRoleId = '4d97b98b-1d4f-4787-a291-c67834d212e7'
var readerRoleId = 'acdd72a7-3385-48ef-bd42-f606fba81ae7'

resource vnet 'Microsoft.Network/virtualNetworks@2024-05-01' existing = {
  name: last(split(vnetId, '/'))
}

resource poolNetworkContributor 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  scope: vnet
  name: guid(vnet.id, devOpsInfrastructurePrincipalId, networkContributorRoleId)
  properties: {
    principalId: devOpsInfrastructurePrincipalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', networkContributorRoleId)
  }
}

resource poolReader 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  scope: vnet
  name: guid(vnet.id, devOpsInfrastructurePrincipalId, readerRoleId)
  properties: {
    principalId: devOpsInfrastructurePrincipalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', readerRoleId)
  }
}

resource devCenter 'Microsoft.DevCenter/devcenters@2024-02-01' = {
  name: 'dc-${poolName}'
  location: location
  tags: tags
  properties: {}
}

resource devCenterProject 'Microsoft.DevCenter/projects@2024-02-01' = {
  name: 'dcp-${poolName}'
  location: location
  tags: tags
  properties: {
    devCenterId: devCenter.id
  }
}

resource pool 'Microsoft.DevOpsInfrastructure/pools@2025-01-21' = {
  name: poolName
  location: location
  tags: tags
  dependsOn: [
    poolNetworkContributor
    poolReader
  ]
  properties: {
    devCenterProjectResourceId: devCenterProject.id
    maximumConcurrency: maximumConcurrency
    organizationProfile: {
      kind: 'AzureDevOps'
      organizations: [
        {
          url: organizationUrl
          projects: empty(projectNames) ? null : projectNames
          parallelism: maximumConcurrency
        }
      ]
      permissionProfile: {
        kind: 'CreatorOnly'
      }
    }
    agentProfile: {
      kind: 'Stateless'
    }
    fabricProfile: {
      kind: 'Vmss'
      sku: {
        name: agentSku
      }
      images: [
        {
          wellKnownImageName: 'ubuntu-24.04/latest'
          buffer: '*'
        }
      ]
      osProfile: {
        logonType: 'Service'
      }
      storageProfile: {
        osDiskStorageAccountType: 'StandardSSD'
      }
      networkProfile: {
        subnetId: subnetId
      }
    }
  }
}

output poolName string = pool.name
output poolId string = pool.id
