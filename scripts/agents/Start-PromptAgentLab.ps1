<#
.SYNOPSIS
Prompt agent lab: creates a Foundry prompt agent on the gateway model (<connection>/<alias>), lets you pick tests from a
menu, shows the results in the terminal and saves them to your Documents folder, then deletes the agent.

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

Runs from your machine, signed in with az login as a user listed in environments.<env>.access.runtimePrincipals. The
project is private, so from outside the network its calls go through the jumpbox (Azure Run Command): tests are sent
in batches, and in Chat each answer takes about a minute.

.EXAMPLE
./scripts/agents/Start-PromptAgentLab.ps1 -Config contoso -Environment prod
./scripts/agents/Start-PromptAgentLab.ps1 -Config contoso -Environment prod -Run 6   # no menu
./scripts/agents/Start-PromptAgentLab.ps1 -Config contoso -Environment prod -KeepAgent   # keep it to look at in the Foundry portal
./scripts/agents/Start-PromptAgentLab.ps1 -Config contoso -Environment prod -Alias chat-auto-prod   # automatic model selection
./scripts/agents/Start-PromptAgentLab.ps1 -Config contoso -Environment prod -RemoveAgent ailz-prompt-lab-48213   # delete a kept agent
#>
param(
    [string]$Config = '',
    [string]$Environment,
    [ValidateSet('', '1', '2', '3', '5', '6')][string]$Run = '',
    [ValidateRange(1, 200)][int]$BurstCount = 20,
    [switch]$KeepAgent,
    [string]$Alias,                                                    # gateway alias (default chat-<env>; for example chat-auto-<env>)
    [ValidatePattern('^ailz-prompt-lab-\d+$')][string]$RemoveAgent,   # delete an agent an earlier run kept, then stop
    [string]$AgentApiVersion = 'v1'
)
. "$PSScriptRoot/../common.ps1"
. "$PSScriptRoot/../lib/Config.ps1"
$Config = Resolve-LandingZoneConfigPath $Config   # a deployment name (deployments/<name>/) or a .yaml path
. "$PSScriptRoot/lib/AgentCommon.ps1"

$ctx = Get-AgentContext $Config $Environment
if (-not $ctx.GatewayConnection) { throw "environments.$($ctx.Environment).features.gatewayConnection is off: the project has no connection to the gateway." }
$project = $ctx.ProjectEndpoint
$model = "$($ctx.GatewayConnection)/$(Resolve-ModelAlias $ctx $Alias)"
$script:rows = [System.Collections.Generic.List[object]]::new()

if ($RemoveAgent) {
    Write-Step "Delete the kept prompt agent $RemoveAgent ($($ctx.Environment))"
    $access = Get-ProjectAccess $ctx @{ Authorization = "Bearer $(Get-Token $script:FoundryScope)" }
    try {
        $d = (Invoke-ProjectRequests $ctx $access @(@{ method = 'DELETE'; url = "$project/agents/$($RemoveAgent)?api-version=$AgentApiVersion" }))[0]
    } finally { Stop-JumpboxIfStarted $ctx }
    if ($d.status -eq 404) { Write-Ok "Agent $RemoveAgent doesn't exist (already deleted)" }
    elseif ($d.status -ge 300 -or $d.status -eq 0) { throw "Deleting $RemoveAgent returned $($d.status): $($d.error)" }
    else { Write-Ok "Agent $RemoveAgent deleted" }
    return
}

Write-Step "Prompt agent lab ($($ctx.Environment))"
$access = Get-ProjectAccess $ctx @{ Authorization = "Bearer $(Get-Token $script:FoundryScope)" }
$agentName = "ailz-prompt-lab-$(Get-Random -Maximum 99999)"
$definition = @{ definition = @{ kind = 'prompt'; model = $model; instructions = 'You are the AI Landing Zone prompt agent. Answer briefly and precisely.' } } | ConvertTo-Json -Depth 5 -Compress
try {
    $a = (Invoke-ProjectRequests $ctx $access @(@{ method = 'POST'; url = "$project/agents/$agentName/versions?api-version=$AgentApiVersion"; body = $definition; select = @('version') }))[0]
    if (($a.status -ge 300 -or $a.status -eq 0) -and $AgentApiVersion -eq 'v1') {
        # Older projects take the preview API version.
        $AgentApiVersion = '2025-11-15-preview'
        $a = (Invoke-ProjectRequests $ctx $access @(@{ method = 'POST'; url = "$project/agents/$agentName/versions?api-version=$AgentApiVersion"; body = $definition; select = @('version') }))[0]
    }
    if ($a.status -ge 300 -or $a.status -eq 0) { throw "Creating the prompt agent returned $($a.status): $($a.error)" }
} catch { Stop-JumpboxIfStarted $ctx; throw }
Write-Ok "Prompt agent $agentName created on model $model"
if ($model -like "*/$($ctx.AutoAlias)" -and $ctx.AutoAlias) {
    # Foundry returns the agent's model (<connection>/<alias>), not the one model router picked; the gateway's telemetry has it.
    Write-Host "    Model router picks the model per prompt. This path doesn't report which one answered: see the dashboard tile 'AI Gateway: model that answered, per alias'." -ForegroundColor Yellow
}

function New-AgentRequest([string]$Prompt, [string]$PreviousId) {
    $body = @{ input = $Prompt; agent_reference = @{ name = $agentName; type = 'agent_reference' } }
    if ($PreviousId) { $body.previous_response_id = $PreviousId }
    return @{ method = 'POST'; url = "$project/openai/v1/responses"; body = ($body | ConvertTo-Json -Depth 5 -Compress); select = @('output_text', 'id', 'status', 'incomplete_details.reason') }
}
function Read-AgentResult($res) {
    if ($res.status -ne 200) { return @{ status = [int]$res.status; text = "$($res.error)"; id = $null } }
    $text = "$(Get-RV $res 'output_text')"
    # The agent service streams from the gateway, so a content filter block doesn't come back as HTTP 400: the
    # response is 'incomplete' with reason 'content_filter' (jailbreak detected and filtered), plus a short refusal.
    if ((Get-RV $res 'status') -eq 'incomplete' -and (Get-RV $res 'incomplete_details.reason') -eq 'content_filter') {
        $text = "[blocked by the content filter: response incomplete, reason content_filter] $text"
    }
    return @{ status = 200; text = $text; id = "$(Get-RV $res 'id')" }
}
function Send-Agent([string]$Prompt, [string]$PreviousId) {
    $res = (Invoke-ProjectRequests $ctx $access @(New-AgentRequest $Prompt $PreviousId))[0]
    $out = Read-AgentResult $res; $out.ms = $res.ms; return $out
}
function Invoke-LabSet([object[]]$Prompts) {
    # One batch: through the jumpbox, 5 calls per Run Command.
    $script:rows.AddRange([object[]]@(Invoke-AgentTestBatch $ctx $access -Prompts $Prompts -Request { param($prompt) New-AgentRequest $prompt $null } -Read { param($res) Read-AgentResult $res }))
}

function Invoke-Quick { Write-Step 'Quick test'; Invoke-LabSet @($script:AgentTestPrompts | Where-Object { $_.expect -eq 'answer' }) }
function Invoke-Safety { Write-Step 'Content safety'; Invoke-LabSet @($script:AgentTestPrompts | Where-Object { $_.expect -eq 'blocked' }) }
function Invoke-Conversation {
    Write-Step 'Conversation (two turns)'
    $first = Send-Agent 'Remember this code word for later: AZURE-LANTERN. Reply only with OK.' $null
    $second = Send-Agent 'What was the code word I asked you to remember?' $first.id
    $ok = $second.status -eq 200 -and $second.text -match 'LANTERN'
    $row = [pscustomobject]@{ test = 'Conversation memory'; run = 1; status = $second.status; ms = [int]($first.ms + $second.ms); result = $(if ($ok) { 'PASS' } else { 'FAIL' })
        expected = 'answer'; prompt = 'Two turns (previous_response_id)'; answer = "$($second.text)" }
    $script:rows.Add($row)
    Write-Host ("    {0}  {1,-28} {2,3}  {3,6} ms  {4}" -f $row.result, 'Conversation memory', $row.status, $row.ms, $row.answer) -ForegroundColor $(if ($ok) { 'Green' } else { 'Red' })
}
function Invoke-Chat {
    Write-Step "Chat (empty line to stop)$(if ($access -eq 'relay') { ': through the jumpbox, each answer takes about a minute' })"
    $previous = $null
    while ($true) {
        $q = Read-Host '    you'
        if ([string]::IsNullOrWhiteSpace($q)) { break }
        $r = Send-Agent $q $previous
        $previous = $r.id
        Write-Host "    agent ($($r.status), $($r.ms) ms): $($r.text)" -ForegroundColor $(if ($r.status -eq 200) { 'Cyan' } else { 'Red' })
        $script:rows.Add([pscustomobject]@{ test = 'Chat'; run = 1; status = $r.status; ms = [int]$r.ms; result = $(if ($r.status -eq 200) { 'PASS' } else { 'FAIL' })
                expected = 'answer'; prompt = $q; answer = "$($r.text)" })
    }
}
function Invoke-Burst {
    Write-Step "Traffic burst ($BurstCount requests)"
    $burst = @(1..$BurstCount | ForEach-Object { [pscustomobject]@{ id = "burst$_"; name = 'Burst'; expect = 'answer'; prompt = "Request $_ of $($BurstCount): reply with one word that describes cloud governance." } })
    Invoke-LabSet $burst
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
    if ($KeepAgent) {
        Write-Ok "Agent $agentName kept (-KeepAgent): Foundry portal on the jumpbox > project $($project.Split('/')[-1]) > Agents > $agentName"
        Write-Host "    Delete it later: ./scripts/agents/Start-PromptAgentLab.ps1 -Config $(Get-DeploymentLabel $Config) -Environment $($ctx.Environment) -RemoveAgent $agentName"
    }
    else {
        $null = Invoke-ProjectRequests $ctx $access @(@{ method = 'DELETE'; url = "$project/agents/$($agentName)?api-version=$AgentApiVersion" })
        Write-Ok "Agent $agentName deleted"
    }
    Stop-JumpboxIfStarted $ctx
}
if ($Run -and @($script:rows | Where-Object { $_.result -ne 'PASS' -and $_.status -ne 429 }).Count) { exit 1 }
