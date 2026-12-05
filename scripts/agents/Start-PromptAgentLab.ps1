<#
.SYNOPSIS
Prompt agent lab for the jumpbox: creates a Foundry prompt agent on the gateway model (<connection>/<alias>), lets you
pick tests from a menu, shows the results in the terminal and saves them to the jumpbox, then deletes the agent.

  1  Quick test           three questions (basic, governance, short reasoning)
  2  Content safety       a jailbreak attempt that the gateway's content safety must block
  3  Conversation         two turns: the agent must remember the first one
  4  Chat                 ask your own questions (empty line to stop)
  5  Traffic burst        N requests in a row, to see the traffic (and any 429 limit) on the dashboard
  6  Run all              1, 2, 3 and 5
  Q  Quit                 saves the results and deletes the agent (-KeepAgent keeps it)

Every call goes project -> prompt agent -> project gateway connection -> AI Gateway -> Foundry model, so it shows on the
dashboard "AI Landing Zone - Monitoring": the Foundry agents row, the AI Gateway rows and the Foundry models row.
Results: Documents\ailz-agent-results\prompt-agent-<time>\results.md and results.json.

Run it on the jumpbox (the project is private), signed in with az login as a user listed in
environments.<env>.access.runtimePrincipals.

.EXAMPLE
./scripts/agents/Start-PromptAgentLab.ps1 -Config config/landing-zone.yaml -Environment prod
./scripts/agents/Start-PromptAgentLab.ps1 -Config config/landing-zone.yaml -Environment prod -Run 6   # no menu
#>
param(
    [string]$Config = "$PSScriptRoot/../../config/landing-zone.yaml",
    [string]$Environment,
    [ValidateSet('', '1', '2', '3', '5', '6')][string]$Run = '',
    [ValidateRange(1, 200)][int]$BurstCount = 20,
    [switch]$KeepAgent,
    [string]$AgentApiVersion = 'v1'
)
. "$PSScriptRoot/../common.ps1"
. "$PSScriptRoot/../lib/Config.ps1"
. "$PSScriptRoot/lib/AgentCommon.ps1"

$ctx = Get-AgentContext $Config $Environment
if (-not $ctx.GatewayConnection) { throw "environments.$($ctx.Environment).features.gatewayConnection is off: the project has no connection to the gateway." }
$project = $ctx.ProjectEndpoint
$model = "$($ctx.GatewayConnection)/$($ctx.ChatAlias)"
$script:headers = @{ Authorization = "Bearer $(Get-Token $script:FoundryScope)"; 'Content-Type' = 'application/json' }
$script:tokenTime = Get-Date
$script:rows = [System.Collections.Generic.List[object]]::new()

Write-Step "Prompt agent lab ($($ctx.Environment))"
Assert-ProjectReachable $project $script:headers
try { Invoke-WebRequest -Uri "$project/agents?api-version=$AgentApiVersion" -Headers $script:headers -TimeoutSec 30 -SkipHttpErrorCheck | Out-Null }
catch { throw "Can't reach the Foundry project ($($_.Exception.Message)). It is private: run this on the jumpbox." }

$agentName = "ailz-prompt-lab-$(Get-Random -Maximum 99999)"
$definition = @{ definition = @{ kind = 'prompt'; model = $model; instructions = 'You are the AI Landing Zone prompt agent. Answer briefly and precisely.' } } | ConvertTo-Json -Depth 5
$a = Invoke-WebRequest -Method Post -Uri "$project/agents/$agentName/versions?api-version=$AgentApiVersion" -Headers $script:headers -Body $definition -SkipHttpErrorCheck
if ([int]$a.StatusCode -ge 300 -and $AgentApiVersion -eq 'v1') {
    # Older projects take the preview API version.
    $AgentApiVersion = '2025-11-15-preview'
    $a = Invoke-WebRequest -Method Post -Uri "$project/agents/$agentName/versions?api-version=$AgentApiVersion" -Headers $script:headers -Body $definition -SkipHttpErrorCheck
}
if ([int]$a.StatusCode -ge 300) { throw "Creating the prompt agent returned $($a.StatusCode): $($a.Content)" }
Write-Ok "Prompt agent $agentName created on model $model"

function Read-ResponseText($json) {
    $parts = foreach ($o in @($json.output)) { if ($o.type -eq 'message') { foreach ($c in @($o.content)) { if ($c.type -eq 'output_text') { $c.text } } } }
    return ($parts -join ' ')
}
function Send-Agent([string]$Prompt, [string]$PreviousId) {
    if (((Get-Date) - $script:tokenTime).TotalMinutes -gt 30) { $script:headers.Authorization = "Bearer $(Get-Token $script:FoundryScope)"; $script:tokenTime = Get-Date }
    $body = @{ input = $Prompt; agent_reference = @{ name = $agentName; type = 'agent_reference' } }
    if ($PreviousId) { $body.previous_response_id = $PreviousId }
    $r = Invoke-WebRequest -Method Post -Uri "$project/openai/v1/responses" -Headers $script:headers -Body ($body | ConvertTo-Json -Depth 5) -SkipHttpErrorCheck -TimeoutSec 180
    if ([int]$r.StatusCode -ne 200) { return @{ status = [int]$r.StatusCode; text = $r.Content; id = $null } }
    $json = $r.Content | ConvertFrom-Json -Depth 30
    return @{ status = 200; text = (Read-ResponseText $json); id = $json.id }
}
$ask = { param($prompt) Send-Agent $prompt $null }

function Invoke-Quick { Write-Step 'Quick test'; $script:rows.AddRange([object[]]@(Invoke-AgentTestSet -Ask $ask -Prompts @($script:AgentTestPrompts | Where-Object { $_.expect -eq 'answer' }))) }
function Invoke-Safety { Write-Step 'Content safety'; $script:rows.AddRange([object[]]@(Invoke-AgentTestSet -Ask $ask -Prompts @($script:AgentTestPrompts | Where-Object { $_.expect -eq 'blocked' }))) }
function Invoke-Conversation {
    Write-Step 'Conversation (two turns)'
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $first = Send-Agent 'Remember this code word for later: AZURE-LANTERN. Reply only with OK.' $null
    $second = Send-Agent 'What was the code word I asked you to remember?' $first.id
    $sw.Stop()
    $ok = $second.status -eq 200 -and $second.text -match 'LANTERN'
    $row = [pscustomobject]@{ test = 'Conversation memory'; run = 1; status = $second.status; ms = [int]$sw.ElapsedMilliseconds; result = $(if ($ok) { 'PASS' } else { 'FAIL' })
        expected = 'answer'; prompt = 'Two turns (previous_response_id)'; answer = "$($second.text)" }
    $script:rows.Add($row)
    Write-Host ("    {0}  {1,-28} {2,3}  {3,6} ms  {4}" -f $row.result, 'Conversation memory', $row.status, $row.ms, $row.answer) -ForegroundColor $(if ($ok) { 'Green' } else { 'Red' })
}
function Invoke-Chat {
    Write-Step 'Chat (empty line to stop)'
    $previous = $null
    while ($true) {
        $q = Read-Host '    you'
        if ([string]::IsNullOrWhiteSpace($q)) { break }
        $sw = [Diagnostics.Stopwatch]::StartNew(); $r = Send-Agent $q $previous; $sw.Stop()
        $previous = $r.id
        Write-Host "    agent ($($r.status), $($sw.ElapsedMilliseconds) ms): $($r.text)" -ForegroundColor $(if ($r.status -eq 200) { 'Cyan' } else { 'Red' })
        $script:rows.Add([pscustomobject]@{ test = 'Chat'; run = 1; status = $r.status; ms = [int]$sw.ElapsedMilliseconds; result = $(if ($r.status -eq 200) { 'PASS' } else { 'FAIL' })
                expected = 'answer'; prompt = $q; answer = "$($r.text)" })
    }
}
function Invoke-Burst {
    Write-Step "Traffic burst ($BurstCount requests)"
    $burst = @(1..$BurstCount | ForEach-Object { [pscustomobject]@{ id = "burst$_"; name = 'Burst'; expect = 'answer'; prompt = "Request $_ of $($BurstCount): reply with one word that describes cloud governance." } })
    $script:rows.AddRange([object[]]@(Invoke-AgentTestSet -Ask $ask -Prompts $burst))
    $limited = @($script:rows | Where-Object { $_.test -eq 'Burst' -and $_.status -eq 429 }).Count
    if ($limited) { Write-Host "    $limited request(s) got 429: the gateway's rate or token limit worked (they count as failed here)." -ForegroundColor Yellow }
}

try {
    $choice = $Run
    while ($true) {
        if (-not $choice) {
            Write-Host ''
            Write-Host '  1  Quick test        2  Content safety     3  Conversation'
            Write-Host "  4  Chat              5  Traffic burst ($BurstCount)   6  Run all (1, 2, 3, 5)"
            Write-Host '  Q  Quit (save results and delete the agent)'
            $choice = (Read-Host '  Choose').Trim().ToUpper()
        }
        switch ($choice) {
            '1' { Invoke-Quick }
            '2' { Invoke-Safety }
            '3' { Invoke-Conversation }
            '4' { Invoke-Chat }
            '5' { Invoke-Burst }
            '6' { Invoke-Quick; Invoke-Safety; Invoke-Conversation; Invoke-Burst }
            'Q' { }
            default { Write-Warn "Unknown choice '$choice'." }
        }
        if ($Run -or $choice -eq 'Q') { break }
        $choice = ''
    }
} finally {
    if ($script:rows.Count) {
        $null = Save-AgentResults -Name 'prompt-agent' -Rows $script:rows -Info ([ordered]@{
                Agent = "Foundry prompt agent $agentName"; Environment = $ctx.Environment; Project = $project
                Model = "$model (project connection to the AI Gateway)"; Time = (Get-Date).ToUniversalTime().ToString('u')
            })
    }
    if ($KeepAgent) { Write-Ok "Agent $agentName kept (-KeepAgent): find it in the Foundry portal, project $($project.Split('/')[-1])" }
    else {
        Invoke-WebRequest -Method Delete -Uri "$project/agents/$($agentName)?api-version=$AgentApiVersion" -Headers $script:headers -SkipHttpErrorCheck | Out-Null
        Write-Ok "Agent $agentName deleted"
    }
}
if ($Run -and @($script:rows | Where-Object { $_.result -ne 'PASS' -and $_.status -ne 429 }).Count) { exit 1 }
