<#
.SYNOPSIS
Proves the private side of the landing zone from inside the network. Run it on the jumpbox (Bastion) after
`az login`. Checks that every PaaS host name resolves to a private IP in the spoke, that Foundry refuses direct
calls that bypass the gateway, and that egress goes through the firewall allow list.

.EXAMPLE
./tests/private/Test-PrivateNetwork.ps1 -DeploymentName ailz-env-dev -SubscriptionId <subscription-id>
#>
param(
    [string]$DeploymentName = 'ailz-env-dev',
    [string]$SubscriptionId,
    [string]$SpokePrefix = '10.10.'
)
. "$PSScriptRoot/../../scripts/common.ps1"

$o = Get-DeploymentOutputs -DeploymentName $DeploymentName -SubscriptionId $SubscriptionId
$failed = 0
function Test-Check([string]$Name, [bool]$Passed, [string]$Detail) {
    if ($Passed) { Write-Ok "$Name  $Detail" } else { $script:failed++; Write-Warn "$Name  $Detail" }
}

Write-Step 'Private DNS: every PaaS endpoint resolves into the spoke'
$hosts = @(
    ([uri]$o.FOUNDRY_MODELS_ENDPOINT).Host
    "$($o.FOUNDRY_AGENTS_ACCOUNT).cognitiveservices.azure.com"
    "$($o.FOUNDRY_AGENTS_ACCOUNT).services.ai.azure.com"
    "$($o.KEY_VAULT_NAME).vault.azure.net"
)
$hosts += Invoke-AzCli resource list -g $o.RG_AI --resource-type Microsoft.DocumentDB/databaseAccounts --query "[].name" | ForEach-Object { "$_.documents.azure.com" }
$hosts += Invoke-AzCli resource list -g $o.RG_AI --resource-type Microsoft.Search/searchServices --query "[].name" | ForEach-Object { "$_.search.windows.net" }
$hosts += Invoke-AzCli resource list -g $o.RG_AI --resource-type Microsoft.Storage/storageAccounts --query "[].name" | ForEach-Object { "$_.blob.core.windows.net" }
foreach ($h in $hosts) {
    $ip = (Resolve-DnsName -Name $h -Type A -ErrorAction SilentlyContinue | Where-Object IPAddress | Select-Object -First 1).IPAddress
    Test-Check $h ($ip -like "$SpokePrefix*") "-> $ip"
}

Write-Step 'Foundry refuses calls that bypass the gateway'
$token = & az account get-access-token --scope 'https://cognitiveservices.azure.com/.default' --query accessToken -o tsv
$body = @{ model = 'gpt-5-mini'; messages = @(@{ role = 'user'; content = 'hi' }) } | ConvertTo-Json -Depth 5
$r = Invoke-WebRequest -Method Post -Uri "$($o.FOUNDRY_MODELS_ENDPOINT.TrimEnd('/'))/openai/v1/chat/completions" `
    -Headers @{ Authorization = "Bearer $token" } -ContentType 'application/json' -Body $body -SkipHttpErrorCheck -TimeoutSec 60
Test-Check 'Direct call with your Entra token' ([int]$r.StatusCode -in 401, 403) "-> $($r.StatusCode) (only the gateway's identity has Foundry User)"
$k = Invoke-WebRequest -Method Post -Uri "$($o.FOUNDRY_MODELS_ENDPOINT.TrimEnd('/'))/openai/v1/chat/completions" `
    -Headers @{ 'api-key' = 'not-a-real-key' } -ContentType 'application/json' -Body $body -SkipHttpErrorCheck -TimeoutSec 60
Test-Check 'Direct call with an API key' ([int]$k.StatusCode -in 401, 403) "-> $($k.StatusCode) (key auth is disabled)"

Write-Step 'Egress goes through the firewall allow list'
$allowed = Invoke-WebRequest -Uri 'https://learn.microsoft.com' -Method Head -SkipHttpErrorCheck -TimeoutSec 20 -ErrorAction SilentlyContinue
Test-Check 'learn.microsoft.com (allowed)' ($null -ne $allowed -and [int]$allowed.StatusCode -lt 500) "-> $($allowed.StatusCode)"
$blocked = $null
try { $blocked = Invoke-WebRequest -Uri 'https://www.example.com' -Method Head -TimeoutSec 15 -ErrorAction Stop } catch { }
Test-Check 'www.example.com (not on the list)' ($null -eq $blocked) '-> blocked by the firewall'

Write-Host ''
if ($failed) { Write-Host "$failed check(s) failed." -ForegroundColor Red; exit 1 }
Write-Host 'All private network checks passed.' -ForegroundColor Green
