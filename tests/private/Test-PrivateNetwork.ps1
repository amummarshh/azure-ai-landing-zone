<#
.SYNOPSIS
Proves the private side of the landing zone from inside the network. Run it on the jumpbox (Bastion) after
`az login`. Checks that every PaaS host name resolves to a private IP in the spoke, that Foundry refuses direct
calls that bypass the gateway, and that egress goes through the firewall allow list.

.EXAMPLE
./tests/private/Test-PrivateNetwork.ps1 -Config contoso -Environment prod
#>
param(
    [string]$Config = '',
    [string]$Environment,
    [string]$DeploymentName,   # instead of -Config/-Environment: the environment's deployment, for example ailz-env-prod
    [string]$SubscriptionId,
    [string]$SpokePrefix       # first octets of the spoke's addresses, for example 10.11.; default: from the configuration
)
. "$PSScriptRoot/../../scripts/common.ps1"
. "$PSScriptRoot/../../scripts/lib/Config.ps1"
. "$PSScriptRoot/../../scripts/lib/Layers.ps1"
# The environment's deployment and subscription come from the configuration (like every other script);
# -DeploymentName and -SubscriptionId override them.
$plan = $null
if (-not $DeploymentName) {
    $Config = Resolve-LandingZoneConfigPath $Config   # a deployment name (deployments/<name>/) or a .yaml path
    $plan = Get-LandingZonePlan -Path $Config
    $e = if ($Environment) { $plan.environments | Where-Object { $_.name -eq $Environment } | Select-Object -First 1 } else { $plan.environments | Select-Object -First 1 }
    if (-not $e) { throw "Environment '$Environment' is not enabled in $Config." }
    $DeploymentName = Get-DeploymentNameFor $plan "env-$($e.name)"
    if (-not $SubscriptionId) { $SubscriptionId = $e.subscriptionId }
    # A new /21 spoke such as 10.11.0.0/21: its private endpoints are in 10.11.x.x.
    if (-not $SpokePrefix -and $e.addressSpace) { $SpokePrefix = ((("$($e.addressSpace)" -split '/')[0] -split '\.')[0..1] -join '.') + '.' }
}
if (-not $SpokePrefix) { throw 'Give -SpokePrefix (the first octets of the spoke addresses, for example 10.11.).' }
Write-Host "Environment deployment $DeploymentName, spoke addresses $SpokePrefix*"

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
    # The answer holds the CNAME chain (privatelink names) too; only A records have an IPAddress (strict mode).
    $ip = "$(@(Resolve-DnsName -Name $h -Type A -ErrorAction SilentlyContinue | Where-Object { $_.PSObject.Properties['IPAddress'] -and $_.IPAddress } | Select-Object -First 1 | ForEach-Object { $_.IPAddress }))"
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
# firewall.jumpboxInternetAccess (on by default) lets the jumpbox, and only the jumpbox, browse the web: from there a
# site that isn't on the list loads by design. The workload subnets stay limited to the allow list.
if ($plan -and [bool]$plan.firewall.jumpboxInternetAccess) {
    Write-Host '    --  www.example.com (not on the list): skipped. firewall.jumpboxInternetAccess lets the jumpbox browse the web; the workload subnets stay on the allow list' -ForegroundColor DarkGray
} else {
    $blocked = $null
    try { $blocked = Invoke-WebRequest -Uri 'https://www.example.com' -Method Head -TimeoutSec 15 -ErrorAction Stop } catch { }
    Test-Check 'www.example.com (not on the list)' ($null -eq $blocked) '-> blocked by the firewall'
}

Write-Host ''
if ($failed) { Write-Host "$failed check(s) failed." -ForegroundColor Red; exit 1 }
Write-Host 'All private network checks passed.' -ForegroundColor Green
