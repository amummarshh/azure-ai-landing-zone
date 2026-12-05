<#
.SYNOPSIS
Tests the Foundry hosted agent (Deploy-HostedAgent.ps1) through its Responses endpoint in the project, and saves the
results. Run it on the jumpbox: the Foundry project is private.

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
$headers = @{ Authorization = "Bearer $(Get-Token $script:FoundryScope)"; 'Content-Type' = 'application/json' }
Write-Step "Foundry hosted agent $Name ($project)"
Assert-ProjectReachable $project $headers
try { $a = Invoke-WebRequest -Uri "$project/agents/$($Name)?api-version=$ApiVersion" -Headers $headers -TimeoutSec 30 -SkipHttpErrorCheck }
catch { throw "Can't reach the Foundry project ($($_.Exception.Message)). It is private: run this on the jumpbox." }
if ([int]$a.StatusCode -ne 200) { throw "Hosted agent $Name not found ($($a.StatusCode)). Run Deploy-HostedAgent.ps1 first." }
Write-Ok 'Agent found'

function Read-ResponseText($json) {
    $parts = foreach ($o in @($json.output)) { if ($o.type -eq 'message') { foreach ($c in @($o.content)) { if ($c.type -eq 'output_text') { $c.text } } } }
    return ($parts -join ' ')
}
$endpoint = "$project/agents/$Name/endpoint/protocols/openai/responses?api-version=$ApiVersion"
$ask = {
    param($prompt)
    $r = Invoke-WebRequest -Method Post -Uri $endpoint -Headers $headers -Body (@{ input = $prompt } | ConvertTo-Json) -SkipHttpErrorCheck -TimeoutSec 300
    if ([int]$r.StatusCode -ne 200) { return @{ status = [int]$r.StatusCode; text = $r.Content } }
    $text = Read-ResponseText ($r.Content | ConvertFrom-Json -Depth 30)
    # The agent reports gateway errors (401/403/429, content filter) as text; take the code from it.
    $status = if ($text -match '^\[gateway call failed\].*Error code: (\d{3})') { [int]$Matches[1] } elseif ($text -match '^\[gateway call failed\]') { 500 } else { 200 }
    return @{ status = $status; text = $text }
}

Write-Step 'Standard agent tests (the first call starts a session)'
$rows = @(Invoke-AgentTestSet -Ask $ask -Repeat $Repeat)
$dir = Save-AgentResults -Name 'hosted-agent' -Rows $rows -Info ([ordered]@{
        Agent = "Foundry hosted agent $Name (Microsoft Agent Framework)"; Environment = $ctx.Environment; Project = $project
        'Gateway alias' = $ctx.ChatAlias; Time = (Get-Date).ToUniversalTime().ToString('u')
    })
if (@($rows | Where-Object { $_.result -ne 'PASS' }).Count) {
    Write-Host 'A 401 or 403 right after deploying means the agent''s gateway role isn''t active yet: wait 5 minutes and run again.' -ForegroundColor Yellow
    exit 1
}
