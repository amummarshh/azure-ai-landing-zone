// The private DNS zones the landing zone uses, keyed by a short name. bootstrap/hub.bicep creates the same zones in
// the hub, and network/private-dns.bicep creates them in the spoke in standalone mode, so both stay in sync.

@export()
@description('Private DNS zone names by key.')
var privateDnsZoneNames = {
  cognitiveservices: 'privatelink.cognitiveservices.azure.com'
  openai: 'privatelink.openai.azure.com'
  aiservices: 'privatelink.services.ai.azure.com'
  cosmos: 'privatelink.documents.azure.com'
  search: 'privatelink.search.windows.net'
  blob: 'privatelink.blob.core.windows.net'
  vault: 'privatelink.vaultcore.azure.net'
  appconfig: 'privatelink.azconfig.io'
  acr: 'privatelink.azurecr.io'
}

@export()
@description('The three zones every Foundry (AIServices) account private endpoint registers in.')
var foundryZoneKeys = [
  'cognitiveservices'
  'openai'
  'aiservices'
]
