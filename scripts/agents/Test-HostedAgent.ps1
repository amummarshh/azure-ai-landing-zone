<#
.SYNOPSIS
Tests the Foundry hosted agent (Deploy-HostedAgent.ps1) through its Responses endpoint in the project, and saves the
results. Runs from your machine or the jumpbox: from outside the network the calls are relayed through the jumpbox
(Azure Run Command).

The standard agent prompts run against the agent: a basic question, a governance question, short reasoning, and a
jailbreak attempt that the gateway's content safety must block. Calls go project -> hosted agent -> AI Gateway ->
Foundry model, so they show on the dashboard "AI Landing Zone - Monitoring": the Foundry agents row (calls to the
agents account), the AI Gateway rows (caller = the agent's identity) and the Foundry models row.
The first call starts a session and can take up to a minute.
Results: Documents\ailz-agent-results\hosted-agent-<time>\results.md and results.json.

.EXAMPLE
./scripts/agents/Test-HostedAgent.ps1 -Config config/landing-zone.yaml -Environment prod
./scripts/agents/Test-HostedAgent.ps1 -Config config/landing-zone.yaml -Environment prod -Repeat 5   # more traffic
#>
param(
    [string]$Config = "$PSScriptRoot/../../config/landing-zone.yaml",
    [string]$Environment,
    [string]$Name = 'ailz-hosted-agent',
    [ValidateRange(1, 50)][int]$Repeat = 1,
    [string]$ApiVersion = 'v1'
)
. "$PSScriptRoot/../common.ps1"
. "$PSScriptRoot/../lib/Config.ps1"
. "$PSScriptRoot/lib/AgentCommon.ps1"

$ctx = Get-AgentContext $Config $Environment
$project = $ctx.ProjectEndpoint
$headers = @{ Authorization = "Bearer $(Get-Token $script:FoundryScope)" }
Write-Step "Foundry hosted agent $Name ($project)"
$access = Get-ProjectAccess $ctx $headers
try {
    $a = (Invoke-ProjectRequests $ctx $access @(@{ method = 'GET'; url = "$project/agents/$($Name)?api-version=$ApiVersion"; select = @('name') }))[0]
    if ($a.status -ne 200) { throw "Hosted agent $Name not found ($($a.status)). Run Deploy-HostedAgent.ps1 first." }
    Write-Ok 'Agent found'

    # All calls in one go (through the jumpbox they are batched), then scored by the standard test set.
    $endpoint = "$project/agents/$Name/endpoint/protocols/openai/responses?api-version=$ApiVersion"
    # With the Microsoft Learn tool, also check that answers about Microsoft products are grounded in the docs.
    $prompts = @($script:AgentTestPrompts) + @($(if (Get-LearnMcpUrl $ctx) { $script:GroundingTestPrompt }))
    $calls = foreach ($p in $prompts) { foreach ($n in 1..$Repeat) { @{ method = 'POST'; url = $endpoint; body = (@{ input = $p.prompt } | ConvertTo-Json -Compress); select = @('output_text') } } }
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
    return @{ status = $status; text = $text; ms = $r.ms }
}
$rows = @(Invoke-AgentTestSet -Ask $ask -Prompts $prompts -Repeat $Repeat)
$dir = Save-AgentResults -Name 'hosted-agent' -Rows $rows -Info ([ordered]@{
        Agent = "Foundry hosted agent $Name (Microsoft Agent Framework)"; Environment = $ctx.Environment; Project = $project
        'Gateway alias' = $ctx.ChatAlias; Time = (Get-Date).ToUniversalTime().ToString('u')
    })
if (@($rows | Where-Object { $_.result -ne 'PASS' }).Count) {
    Write-Host 'A 401 or 403 right after deploying means the agent''s gateway role isn''t active yet: wait 5 minutes and run again.' -ForegroundColor Yellow
    exit 1
}
