<#
.SYNOPSIS
Tests the Foundry hosted agent (Deploy-HostedAgent.ps1) through its Responses endpoint in the project, and saves the
results. Runs from your machine or the jumpbox: from outside the network the calls are relayed through the jumpbox
(Azure Run Command).

The standard agent prompts run against the agent: a basic question, a governance question, short reasoning, and a
jailbreak attempt that the gateway's content safety must block. Calls go project -> hosted agent -> AI Gateway ->
Foundry model, so they show on the dashboard "AI Landing Zone - Monitoring": the Foundry agents row (calls to the
agents account), the AI Gateway rows (caller = the agent's identity) and the Foundry models row.
The first call starts a session and can take up to a minute. When the agent's web chat (<name>-chat) is deployed, one
more message goes through it, to check the path browser -> web chat -> hosted agent.
Results: Documents\ailz-agent-results\hosted-agent-<time>\results.md and results.json.

.EXAMPLE
./scripts/agents/Test-HostedAgent.ps1 -Config contoso -Environment prod
./scripts/agents/Test-HostedAgent.ps1 -Config contoso -Environment prod -Repeat 5   # more traffic
#>
param(
    [string]$Config = '',
    [string]$Environment,
    [string]$Name = 'ailz-hosted-agent',
    [ValidateRange(1, 50)][int]$Repeat = 1,
    [string]$ApiVersion = 'v1'
)
. "$PSScriptRoot/../common.ps1"
. "$PSScriptRoot/../lib/Config.ps1"
$Config = Resolve-LandingZoneConfigPath $Config   # a deployment name (deployments/<name>/) or a .yaml path
. "$PSScriptRoot/lib/AgentCommon.ps1"

$ctx = Get-AgentContext $Config $Environment
$project = $ctx.ProjectEndpoint
$headers = @{ Authorization = "Bearer $(Get-Token $script:FoundryScope)" }
Write-Step "Foundry hosted agent $Name ($project)"
$access = Get-ProjectAccess $ctx $headers
$chat = Get-ChatApp $ctx (Get-HostedChatName $Name)
try {
    $a = (Invoke-ProjectRequests $ctx $access @(@{ method = 'GET'; url = "$project/agents/$($Name)?api-version=$ApiVersion"; select = @('name', 'versions.latest.definition.environment_variables.MODEL_ALIAS') }))[0]
    if ($a.status -ne 200) { throw "Hosted agent $Name not found ($($a.status)). Run Deploy-HostedAgent.ps1 first." }
    $alias = "$(Get-RV $a 'versions.latest.definition.environment_variables.MODEL_ALIAS')"; if (-not $alias) { $alias = $ctx.ChatAlias }
    Write-Ok "Agent found; it calls the gateway alias $alias$(if ($alias -eq $ctx.AutoAlias) { ' (automatic model selection: [model] shows which model answered)' })"

    # All calls in one go (through the jumpbox they are batched), then scored by the standard test set.
    $endpoint = "$project/agents/$Name/endpoint/protocols/openai/responses?api-version=$ApiVersion"
    # With the Microsoft Learn tool, also check that answers about Microsoft products are grounded in the docs.
    $prompts = @($script:AgentTestPrompts) + @($(if (Get-LearnMcpUrl $ctx) { $script:GroundingTestPrompt }))
    $calls = @(foreach ($p in $prompts) { foreach ($n in 1..$Repeat) { @{ method = 'POST'; url = $endpoint; body = (@{ input = $p.prompt } | ConvertTo-Json -Compress); select = @('output_text', 'metadata.served_model') } } })
    # Last: one message through the agent's web chat (our own app: no Foundry token), after the session is warm.
    if ($chat) { $calls += @{ method = 'POST'; url = "$($chat.url)/api/chat"; noAuth = $true; body = (@{ message = 'Reply with exactly this text and nothing else: WEB-CHAT-OK' } | ConvertTo-Json -Compress); select = @('answer', 'status', 'model') } }
    Write-Step 'Standard agent tests (the first call starts a session and can take a minute)'
    $script:answers = [System.Collections.Queue]::new(@(Invoke-ProjectRequests $ctx $access @($calls)))
} finally { Stop-JumpboxIfStarted $ctx }

$ask = {
    param($prompt)
    $r = $script:answers.Dequeue()
    if ($r.status -ne 200) { return @{ status = [int]$r.status; text = "$($r.error)"; ms = $r.ms } }
    $text = "$(Get-RV $r 'output_text')"
    # The agent reports gateway errors (401/403/429, content filter) as text; take the code from it.
    $status = if ($text -match '^\[gateway call failed\].*Error code: (\d{3})') { [int]$Matches[1] } elseif ($text -match '^\[gateway call failed\]') { 500 } else { 200 }
    return @{ status = $status; text = $text; ms = $r.ms; model = "$(Get-RV $r 'metadata.served_model')" }
}
$rows = @(Invoke-AgentTestSet -Ask $ask -Prompts $prompts -Repeat $Repeat)
if ($chat) {
    Write-Step "Web chat $(Get-HostedChatName $Name) -> hosted agent"
    $c = $script:answers.Dequeue()
    $text = if ($c.status -eq 200) { "$(Get-RV $c 'answer')" } else { "$($c.error)" }
    $ok = $c.status -eq 200 -and (Get-RV $c 'status') -eq 'ok' -and $text -match 'WEB-CHAT-OK'
    $cm = "$(Get-RV $c 'model')"
    $rows += [pscustomobject]@{ test = 'Web chat to the agent'; run = 1; status = [int]$c.status; ms = [int]$c.ms
        result = $(if ($ok) { 'PASS' } else { 'FAIL' }); expected = 'answer'; model = $cm; prompt = 'Reply with exactly: WEB-CHAT-OK'; answer = $text }
    $tag = if ($cm) { "[$(Get-ShortModelName $cm)] " } else { '' }
    Write-Host ("    {0}  {1,-28} {2,3}  {3,6} ms  {4}{5}" -f $rows[-1].result, 'Web chat to the agent', $c.status, $c.ms, $tag, $(if ($text.Length -gt 90) { $text.Substring(0, 90) + '...' } else { $text })) -ForegroundColor $(if ($ok) { 'Green' } else { 'Red' })
}
$dir = Save-AgentResults -Name 'hosted-agent' -Rows $rows -Info ([ordered]@{
        Agent = "Foundry hosted agent $Name (Microsoft Agent Framework)"; Environment = $ctx.Environment; Project = $project
        'Gateway alias' = $alias; 'Web chat' = $(if ($chat) { $chat.url } else { 'not deployed' }); Time = (Get-Date).ToUniversalTime().ToString('u')
    })
if ($chat) { Write-Host "Chat yourself: open $($chat.url) in Edge on the jumpbox (through Bastion)." -ForegroundColor Green }
if (@($rows | Where-Object { $_.result -ne 'PASS' }).Count) {
    Write-Host 'A 401 or 403 right after deploying means a role assignment (the agent''s gateway roles, or the web chat''s Foundry User) isn''t active yet: wait 5 minutes and run again.' -ForegroundColor Yellow
    exit 1
}
