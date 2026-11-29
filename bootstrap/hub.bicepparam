// Prerequisite hub in the connectivity subscription. See docs/02-prepare-environment.md.
using './hub.bicep'

param location = 'eastus2'
param hubAddressSpace = '10.0.0.0/22'
// Address spaces of every spoke that peers to this hub (dev 10.10.0.0/21, prod 10.11.0.0/21).
param spokeAddressRanges = [
  '10.10.0.0/16'
  '10.11.0.0/16'
]
// Jumpbox subnets of the spokes (the /27 at index 38 of each spoke /21). They may browse the Azure and Foundry portals.
param jumpboxSubnetRanges = [
  '10.10.4.192/27'
  '10.11.4.192/27'
]
param firewallSku = 'Basic'
param tags = {
  workload: 'connectivity-hub'
  environment: 'shared'
}
