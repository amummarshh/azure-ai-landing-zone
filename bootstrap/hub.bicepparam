// Prerequisite hub in the connectivity subscription. See docs/02-prepare-environment.md.
using './hub.bicep'

param location = 'eastus2'
param hubAddressSpace = '10.0.0.0/22'
param spokeAddressRanges = [
  '10.10.0.0/16'
]
param firewallSku = 'Basic'
param tags = {
  workload: 'connectivity-hub'
  environment: 'shared'
}
