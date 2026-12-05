<#
.SYNOPSIS
Tests the Container App agent (Deploy-ContainerAppAgent.ps1) the way a user of its web chat would, and saves the
results. Run it on the jumpbox: the app is reachable only inside the network.

  1. Health check (/healthz)
  2. The standard agent prompts: a basic question, a governance question, short reasoning, and a jailbreak attempt
     that the gateway's content safety must block
  3. A two-turn conversation (the agent must remember the first turn)
Every call goes browser-path -> agent -> AI Gateway -> Foundry model, so it shows on the dashboard
"AI Landing Zone - Monitoring" (AI Gateway rows in 5-15 minutes, Foundry models rows 10-20 minutes later).
Results: Documents\ailz-agent-results\container-app-agent-<time>\results.md and results.json.

.EXAMPLE
./scripts/agents/Test-ContainerAppAgent.ps1 -Config config/landing-zone.yaml -Environment prod
./scripts/agents/Test-ContainerAppAgent.ps1 -Config config/landing-zone.yaml -Environment prod -Repeat 5   # more traffic
#>
param(
    [string]$Config = "$PSScriptRoot/../../config/landing-zone.yaml",
    [string]$Environment,
    [string]$Name = 'ailz-chat-agent',
    [ValidateRange(1, 50)][int]$Repeat = 1,
    [string]$Url    # test another copy instead, for example a local run: http://localhost:8000
)
. "$PSScriptRoot/../common.ps1"
. "$PSScriptRoot/../lib/Config.ps1"
. "$PSScriptRoot/lib/AgentCommon.ps1"

$ctx = Get-AgentContext $Config $Environment
if ($Url) { $appUrl = $Url.TrimEnd('/') }
else {
    $appId = "/subscriptions/$($ctx.SubscriptionId)/resourceGroups/$($ctx.ResourceGroup)/providers/Microsoft.App/containerApps/$Name"
    $fqdn = Invoke-AzCli resource show --ids $appId --api-version 2024-03-01 --query properties.configuration.ingress.fqdn -AllowFailure
    if (-not $fqdn) { throw "Container app $Name not found in $($ctx.ResourceGroup). Run Deploy-ContainerAppAgent.ps1 first." }
    $appUrl = "https://$fqdn"
}

Write-Step "Container App agent $(if ($Url) { 'at' } else { $Name }) ($appUrl)"
try { $h = Invoke-RestMethod -Uri "$appUrl/healthz" -TimeoutSec 30 }
catch { throw "Can't reach $appUrl ($($_.Exception.Message)). The app is private: run this on the jumpbox (or another machine in the network)." }
Write-Ok "Healthy: alias $($h.alias) on $($h.gateway)"

function Send-Chat([string]$Message, [string]$SessionId) {
    $body = @{ message = $Message; session_id = $SessionId } | ConvertTo-Json
    $r = Invoke-RestMethod -Method Post -Uri "$appUrl/api/chat" -Body $body -ContentType 'application/json' -TimeoutSec 180
    $status = if ($r.status -eq 'ok') { 200 } elseif ($r.answer -match 'Error code: (\d{3})') { [int]$Matches[1] } else { 500 }
    return @{ status = $status; text = $r.answer; session = $r.session_id }
}

Write-Step 'Standard agent tests'
$rows = @(Invoke-AgentTestSet -Repeat $Repeat -Ask { param($prompt) Send-Chat $prompt $null })

Write-Step 'Two-turn conversation'
$sw = [Diagnostics.Stopwatch]::StartNew()
$first = Send-Chat 'Remember this code word for later: AZURE-LANTERN. Reply only with OK.' $null
$second = Send-Chat 'What was the code word I asked you to remember?' $first.session
$sw.Stop()
$remembered = $second.text -match 'LANTERN'
$rows += [pscustomobject]@{ test = 'Conversation memory'; run = 1; status = $second.status; ms = [int]$sw.ElapsedMilliseconds
    result = $(if ($remembered) { 'PASS' } else { 'FAIL' }); expected = 'answer'; prompt = 'Two turns, same session'; answer = $second.text }
Write-Host ("    {0}  {1,-28} {2,3}  {3,6} ms  {4}" -f $rows[-1].result, 'Conversation memory', $second.status, $rows[-1].ms, $second.text) -ForegroundColor $(if ($remembered) { 'Green' } else { 'Red' })

$dir = Save-AgentResults -Name 'container-app-agent' -Rows $rows -Info ([ordered]@{
        Agent = "Container App $Name (Microsoft Agent Framework)"; Environment = $ctx.Environment; URL = $appUrl
        'Gateway alias' = $ctx.ChatAlias; 'Caller identity' = $ctx.WorkloadIdentity.name; Time = (Get-Date).ToUniversalTime().ToString('u')
    })
Write-Host "Open the web chat on the jumpbox: $appUrl" -ForegroundColor Green
if (@($rows | Where-Object { $_.result -ne 'PASS' }).Count) { exit 1 }
