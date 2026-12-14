<#
.SYNOPSIS
Tests the Container App agent (Deploy-ContainerAppAgent.ps1) the way a user of its web chat would, and saves the
results. Runs from your machine: the app is private, so from outside the network its calls go through the jumpbox
(Azure Run Command).

  1. Health check (/healthz)
  2. The standard agent prompts: a basic question, a governance question, short reasoning, and a jailbreak attempt
     that the gateway's content safety must block
  3. With the Microsoft Learn tool: a question that must be answered from Microsoft Learn, with the link
  4. A two-turn conversation (the agent must remember the first turn)
Every call goes browser-path -> agent -> AI Gateway -> Foundry model, so it shows on the dashboard
"AI Landing Zone - Monitoring" (AI Gateway rows in 5-15 minutes, Foundry models rows 10-20 minutes later).
Results: Documents\ailz-agent-results\container-app-agent-<time>\results.md and results.json.

.EXAMPLE
./scripts/agents/Test-ContainerAppAgent.ps1 -Config contoso -Environment prod
./scripts/agents/Test-ContainerAppAgent.ps1 -Config contoso -Environment prod -Repeat 5   # more traffic
#>
param(
    [string]$Config = '',
    [string]$Environment,
    [string]$Name = 'ailz-chat-agent',
    [ValidateRange(1, 50)][int]$Repeat = 1,
    [string]$Url    # test another copy instead, for example a local run: http://localhost:8000
)
. "$PSScriptRoot/../common.ps1"
. "$PSScriptRoot/../lib/Config.ps1"
$Config = Resolve-LandingZoneConfigPath $Config   # a deployment name (deployments/<name>/) or a .yaml path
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
# The app is private: call it directly when this machine can reach it, otherwise through the jumpbox (Run Command).
$access = 'direct'
if (-not $Url) {
    try { Invoke-RestMethod -Uri "$appUrl/healthz" -TimeoutSec 10 | Out-Null }
    catch {
        if (-not $ctx.Jumpbox) { throw "Can't reach $appUrl ($($_.Exception.Message)) and there is no jumpbox to relay through. Run this inside the network." }
        $access = 'relay'
        Write-Ok "The web chat is private: the test calls go through the jumpbox $($ctx.Jumpbox.name) (Azure Run Command)"
    }
}
function Read-Chat($res) {
    if ($res.status -ne 200) { return @{ status = [int]$res.status; text = "$($res.error)" } }
    $answer = "$(Get-RV $res 'answer')"
    $status = if ((Get-RV $res 'status') -eq 'ok') { 200 } elseif ($answer -match 'Error code: (\d{3})') { [int]$Matches[1] } else { 500 }
    return @{ status = $status; text = $answer; model = "$(Get-RV $res 'model')" }
}
$chatRequest = { param($prompt, $session) @{ method = 'POST'; url = "$appUrl/api/chat"; noAuth = $true
        body = (@{ message = $prompt; session_id = $session } | ConvertTo-Json -Compress); select = @('answer', 'status', 'session_id', 'model') } }

try {
    $h = (Invoke-ProjectRequests $ctx $access @(@{ method = 'GET'; url = "$appUrl/healthz"; noAuth = $true; select = @('label', 'alias', 'gateway', 'learn') }))[0]
    if ($h.status -ne 200) { throw "The web chat didn't answer its health check (HTTP $($h.status)): $($h.error). Check the app: Azure portal > $Name > Revisions and replicas." }
    Write-Ok "Healthy: talks to $(@((Get-RV $h 'label'), (Get-RV $h 'alias')) | Where-Object { $_ } | Select-Object -First 1) ($(Get-RV $h 'gateway'))"

    Write-Step 'Standard agent tests'
    # With the Learn tool (gateway backend), also check that answers come from Microsoft Learn with a link.
    $prompts = @($script:AgentTestPrompts) + @($(if ((Get-RV $h 'learn') -eq $true) { $script:GroundingTestPrompt }))
    $rows = @(Invoke-AgentTestBatch $ctx $access -Prompts $prompts -Repeat $Repeat -Request { param($prompt) & $chatRequest $prompt $null } -Read { param($res) Read-Chat $res })

    Write-Step 'Two-turn conversation'
    $first = (Invoke-ProjectRequests $ctx $access @(& $chatRequest 'Remember this code word for later: AZURE-LANTERN. Reply only with OK.' $null))[0]
    $second = (Invoke-ProjectRequests $ctx $access @(& $chatRequest 'What was the code word I asked you to remember?' "$(Get-RV $first 'session_id')"))[0]
    $reply = Read-Chat $second
    $remembered = $reply.status -eq 200 -and $reply.text -match 'LANTERN'
    $rows += [pscustomobject]@{ test = 'Conversation memory'; run = 1; status = $reply.status; ms = [int]($first.ms + $second.ms)
        result = $(if ($remembered) { 'PASS' } else { 'FAIL' }); expected = 'answer'; model = $reply.model; prompt = 'Two turns, same session'; answer = $reply.text }
    $tag = if ($reply.model) { "[$(Get-ShortModelName $reply.model)] " } else { '' }
    Write-Host ("    {0}  {1,-28} {2,3}  {3,6} ms  {4}{5}" -f $rows[-1].result, 'Conversation memory', $reply.status, $rows[-1].ms, $tag, $reply.text) -ForegroundColor $(if ($remembered) { 'Green' } else { 'Red' })
} finally { Stop-JumpboxIfStarted $ctx }

$dir = Save-AgentResults -Name 'container-app-agent' -Rows $rows -Info ([ordered]@{
        Agent = "Container App $Name (Microsoft Agent Framework)"; Environment = $ctx.Environment; URL = $appUrl
        'Gateway alias' = $ctx.ChatAlias; 'Caller identity' = $ctx.WorkloadIdentity.name; Time = (Get-Date).ToUniversalTime().ToString('u')
    })
Write-Host "Chat yourself: open $appUrl in Edge on the jumpbox (Azure portal > VM $(if ($ctx.Jumpbox) { $ctx.Jumpbox.name } else { '<jumpbox>' }) > Connect > Bastion)." -ForegroundColor Green
if (@($rows | Where-Object { $_.result -ne 'PASS' }).Count) { exit 1 }
