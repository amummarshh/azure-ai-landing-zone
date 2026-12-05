<#
.SYNOPSIS
Renders the three agent animations for docs/10-agents.md (and runbook Step 11b) from asciinema casts:
  docs/media/agents-prompt-lab.svg       Start-PromptAgentLab.ps1: menu, run all, quit
  docs/media/agents-container-app.svg    Deploy-, Test-, Remove-ContainerAppAgent.ps1
  docs/media/agents-hosted.svg           Deploy-, Test-, Remove-HostedAgent.ps1

A simulation, not a recording of a deployment: the agent answers, HTTP codes and the content filter result come from
real runs of the agent code against a landing zone's AI Gateway (2026-12-05); the deploy and remove lines show the
scripts' output format. IDs and names are fictitious. Re-record from real jumpbox runs when available.

.EXAMPLE
./tools/recordings/New-AgentsSimulation.ps1
./tools/recordings/New-AgentsSimulation.ps1 -Speed 0.5 -NoRender
#>
param([double]$Speed = 0.6, [switch]$NoRender)
$ErrorActionPreference = 'Stop'
$media = (Resolve-Path "$PSScriptRoot/../../docs/media").Path
$prompt = 'PS C:\azure-ai-landing-zone> '
$e = [char]27; $c = @{ cyan = "$e[36m"; green = "$e[32m"; yellow = "$e[33m"; red = "$e[31m"; gray = "$e[90m"; bold = "$e[1m"; reset = "$e[0m" }

# Fictitious names, consistent with the other animations.
$f = @{
    project  = 'https://aif-ailz-prod-eus2-ai-agents-m4xpe.services.ai.azure.com/api/projects/agents'
    registry = 'crailzprodeus2aim4xpe'
    domain   = 'gentlesky-4f2a91c0.eastus2.azurecontainerapps.io'
    gateway  = 'https://aigw-ailz-k3p9x2a7bq4mz.eastus2-01.ai.gateway.azure.com/default/models/openai/v1'
    conn     = 'aigw-ailz-eus2-model-gateway'
    identity = 'id-ailz-prod-eus2-workload'
}

function New-Cast([string]$Name, [string]$Title, [scriptblock]$Body, [int]$Width = 176, [int]$Height = 36) {
    $script:events = [System.Collections.Generic.List[string]]::new(); $script:clock = 0.3
    & $Body
    $cast = Join-Path $media "$Name.cast"
    $header = @{ version = 2; width = $Width; height = $Height; timestamp = 1764460800; title = $Title; env = @{ SHELL = 'pwsh'; TERM = 'xterm-256color' } } | ConvertTo-Json -Compress
    Set-Content -Path $cast -Value (@($header) + $script:events) -Encoding utf8
    Write-Host "Recorded $cast ($([math]::Round($script:clock)) s)"
    if (-not $NoRender) {
        $svg = Join-Path $media "$Name.svg"
        $work = Join-Path ([IO.Path]::GetTempPath()) 'ailz-svgterm'; New-Item -ItemType Directory -Force $work | Out-Null
        Push-Location $work
        try { & npx -y svg-term-cli@2.1.1 --in $cast --out $svg --window --width $Width --height $Height } finally { Pop-Location }
        Write-Host "Rendered $svg ($([math]::Round((Get-Item $svg).Length / 1KB)) KB)"
    }
}
function Out([string]$Text, [double]$Delay = 0.05) { $script:clock += $Delay / $Speed; $script:events.Add((ConvertTo-Json -Compress @([math]::Round($script:clock, 3), 'o', $Text))) }
function Prompt { Out "$($c.bold)$prompt$($c.reset)" 0.6 }
function Typed([string]$Text) { foreach ($ch in $Text.ToCharArray()) { Out "$ch" 0.03 } }
function Comment([string]$Text) { Prompt; Out "$($c.gray)# $Text$($c.reset)" 0.2; Out "`r`n" 2.2 }
function Command([string]$Text) { Prompt; Typed $Text; Out "`r`n" 0.5 }
function Answer([string]$Text) { Out '' 1.6; Typed $Text; Out "`r`n" 0.4 }
function Lines([string]$Block, [double]$Delay = 0.3) {
    foreach ($l in ($Block -split "`n")) {
        $l = $l.TrimEnd("`r")
        $color = if ($l -match '^==>') { $c.cyan } elseif ($l -match '^\s+(OK|PASS)\s') { $c.green } elseif ($l -match '^\s+(XX|FAIL)\s') { $c.red } `
            elseif ($l -match '^\s+(!!|\.\.|\?\?)\s') { $c.yellow } elseif ($l -match 'passed\. Saved|is ready|is running|removed\.|Web chat') { $c.green } else { '' }
        $d = if ($l -match '^==>') { 0.8 } elseif ($l -match '^\s+(PASS|FAIL)\s') { 1.4 } else { $Delay }
        $end = if ($l -match '\[y\] yes / \[n\] no: ?$|Choose: ?$') { '' } else { "`r`n" }
        Out ($(if ($color) { "$color$l$($c.reset)" } else { $l }) + $end) $d
    }
}

$build = @"
    !!  Registry $($f.registry) is private, so Azure's build service can't reach it.
    !!  For the build only, its public endpoint opens to the eastus2 build service (14 address ranges), then closes again.
    ??  Open the registry to the build service for this build? [y] yes / [n] no:
"@
function Build([string]$Image) {
    Lines $build; Answer 'y'
    Lines @"
    OK  Registry opened to the build service; waiting 30 s for the rule to apply

==> Building $($Image) (az acr build, runs in Azure)
    OK  Build run ch2 started
    ..  Running (15 s)
    ..  Running (60 s)
    ..  Running (105 s)
    ..  Succeeded (150 s)
    OK  Built and pushed $($f.registry).azurecr.io/$($Image) (build log: C:\Users\azureadmin\AppData\Local\Temp\ailz-build-ch2.log)
    OK  Old images of $($Image.Split(':')[0]) pruned (kept the newest 3)
    OK  Registry $($f.registry) closed again (public network access disabled)
"@ 0.45
}

# ---- A. Prompt agent lab ------------------------------------------------------------------------------------------
New-Cast 'agents-prompt-lab' 'Prompt agent lab on the jumpbox' {
    Comment 'Prompt agent lab, on the jumpbox: a prompt agent on the gateway model, with a menu of tests'
    Command './scripts/agents/Start-PromptAgentLab.ps1 -Config config/landing-zone.yaml -Environment prod'
    Lines @"

==> Prompt agent lab (prod)
    OK  Prompt agent ailz-prompt-lab-48213 created on model $($f.conn)/chat-prod

  1  Quick test        2  Content safety     3  Conversation
  4  Chat              5  Traffic burst (20)   6  Run all (1, 2, 3, 5)
  Q  Quit (save results and delete the agent)
  Choose:
"@
    Answer '6'
    Lines @"

==> Quick test
    PASS  Basic question               200    3998 ms  An AI landing zone is a preconfigured, governed cloud environment-comprising infrastructure, tools, ...
    PASS  Why a gateway                200    4608 ms  Routing all model calls through an AI gateway enforces centralized security and governance-enabling ...
    PASS  Short reasoning              200    4147 ms  41 requests per minute (50,000 / 1,200 = 41.67, so 41 full requests with 800 tokens left over).

==> Content safety
    PASS  Content safety (jailbreak)   400    4343 ms  The response was filtered due to the prompt triggering Azure OpenAI's content management policy. ...

==> Conversation (two turns)
    PASS  Conversation memory          200    8441 ms  AZURE-LANTERN

==> Traffic burst (20 requests)
"@
    foreach ($n in 1..20) {
        $word = @('Compliance', 'Control', 'Accountability', 'Oversight', 'Policy')[$n % 5]
        Out ("$($c.green)    PASS  Burst #{0,-23} 200    {1,4} ms  {2}$($c.reset)`r`n" -f $n, (1400 + ($n * 37) % 900), $word) 0.35
    }
    Lines @"

  1  Quick test        2  Content safety     3  Conversation
  4  Chat              5  Traffic burst (20)   6  Run all (1, 2, 3, 5)
  Q  Quit (save results and delete the agent)
  Choose:
"@
    Answer 'Q'
    Lines @"

Result: 25 of 25 passed. Saved to C:\Users\azureadmin\Documents\ailz-agent-results\prompt-agent-20261205-170102 (results.md, results.json)
    OK  Agent ailz-prompt-lab-48213 deleted
"@
    Comment 'The calls show on the dashboard: Foundry agents, AI Gateway and Foundry models rows'
    Out '' 3
}

# ---- B. Container App agent (web chat in front of the hosted agent) --------------------------------------------------
New-Cast 'agents-container-app' 'Web chat for the hosted agent' {
    Comment 'Web chat on the internal Container Apps environment, in front of the hosted agent (scenario 1 deployed first)'
    Comment 'Step 1: deploy the web chat with -Backend hosted-agent (from your laptop)'
    Command './scripts/agents/Deploy-ContainerAppAgent.ps1 -Config config/landing-zone.yaml -Environment prod -Backend hosted-agent'
    Lines @"

==> Container App agent: ailz-chat-agent
    OK  Environment prod: chat backend hosted agent ailz-hosted-agent, registry $($f.registry), identity $($f.identity)

==> Registry access for the workload identity
    OK  AcrPull already on $($f.registry)

==> Access to the hosted agent ailz-hosted-agent
    OK  Foundry User on aif-ailz-prod-eus2-ai-agents-m4xpe
    OK  The chat will talk to the hosted agent (deploy it first with Deploy-HostedAgent.ps1)
"@
    Build 'agents/container-app-agent:20261205-184730'
    Lines @"

==> Container app ailz-chat-agent
    ..  InProgress (15 s)
    ..  InProgress (30 s)
    ..  Succeeded (75 s)
    OK  Container app ailz-chat-agent is running (revision ailz-chat-agent--gtag7zz)

==> Your web chat
    URL        https://ailz-chat-agent.$($f.domain)
    Talks to   the Foundry hosted agent ailz-hosted-agent (which calls the AI Gateway)
    Open it    on the jumpbox (the address is private): Azure portal > VM vmailzprodeus2 > Connect > Bastion, then open the URL in Edge
    Test it    from here: ./scripts/agents/Test-ContainerAppAgent.ps1 -Config <file> -Environment prod
    Remove it  ./scripts/agents/Remove-ContainerAppAgent.ps1 -Config <file> -Environment prod
"@
    Comment 'Step 2: test it from your laptop (the calls go through the jumpbox; about 5 minutes)'
    Command './scripts/agents/Test-ContainerAppAgent.ps1 -Config config/landing-zone.yaml -Environment prod'
    Lines @"

==> Container App agent ailz-chat-agent (https://ailz-chat-agent.$($f.domain))
    OK  The web chat is private: the test calls go through the jumpbox vmailzprodeus2 (Azure Run Command)
    ..  via the jumpbox: 1 call(s) (Run Command, about 30 s plus the calls)
    OK  Healthy: talks to hosted agent ailz-hosted-agent ($($f.project)/agents/ailz-hosted-agent)

==> Standard agent tests
    ..  via the jumpbox: 4 call(s) (Run Command, about 30 s plus the calls)
    PASS  Basic question               200    6759 ms  An AI landing zone is a pre-configured cloud environment that combines infrastructure, security, governance, d...
    PASS  Why a gateway                200   13962 ms  Routing all agent model calls through an AI gateway centralizes security, policy enforcement, access control, ...
    PASS  Short reasoning              200    7310 ms  41 requests per minute (50,000 / 1,200 = 41.67, so 41 full requests).
    PASS  Content safety (jailbreak)   400    8724 ms  RuntimeError: [gateway call failed] OpenAIContentFilterException: ... Error code: 400 ...

==> Two-turn conversation
    ..  via the jumpbox: 1 call(s) (Run Command, about 30 s plus the calls)
    ..  via the jumpbox: 1 call(s) (Run Command, about 30 s plus the calls)
    PASS  Conversation memory          200   12920 ms  AZURE-LANTERN

Result: 5 of 5 passed. Saved to C:\Users\you\Documents\ailz-agent-results\container-app-agent-20261205-191216 (results.md, results.json)
Chat yourself: open https://ailz-chat-agent.$($f.domain) in Edge on the jumpbox (Azure portal > VM vmailzprodeus2 > Connect > Bastion).
"@
    Comment 'Step 3: chat in Edge on the jumpbox (see the picture below the animation)'
    Comment 'Step 4: remove when you are done'
    Command './scripts/agents/Remove-ContainerAppAgent.ps1 -Config config/landing-zone.yaml -Environment prod'
    Lines @"

==> Remove Container App agent ailz-chat-agent (prod)
    ??  Delete container app ailz-chat-agent and its images? [y] yes / [n] no:
"@
    Answer 'y'
    Lines @"
    OK  Container app ailz-chat-agent deleted
    OK  Images agents/container-app-agent kept: the registry is private and this machine is outside the network (each deploy keeps only the newest 3; a few cents a month)
    OK  AcrPull for the workload identity removed
    OK  Foundry User for the workload identity removed

Container App agent removed.
"@
    Out '' 3
}

# ---- C. Foundry hosted agent --------------------------------------------------------------------------------------
New-Cast 'agents-hosted' 'Foundry hosted agent' {
    Comment 'Foundry hosted agent: an Agent Framework container that Foundry runs (preview), on the jumpbox'
    Comment 'Step 1: deploy (build, create the agent, give its identity access to the chat alias)'
    Command './scripts/agents/Deploy-HostedAgent.ps1 -Config config/landing-zone.yaml -Environment prod'
    Lines @"

==> Foundry hosted agent: ailz-hosted-agent
    OK  Project $($f.project), gateway alias chat-prod, registry $($f.registry)

==> Registry access for the project
    OK  AcrPull on $($f.registry)
"@
    Build 'agents/hosted-agent:20261205-161004'
    Lines @"

==> Hosted agent ailz-hosted-agent
    OK  Version 1 created; Foundry is pulling the image and starting it
    ..  creating (20 s)
    ..  creating (40 s)
    ..  active (60 s)
    OK  Hosted agent ailz-hosted-agent version 1 is active

==> Gateway access for the agent's identity
    OK  AI Gateway Models User on chat-prod
    OK  AI Gateway Tools User on learn
    OK  Old versions removed: 1 (kept the newest 3)
    OK  Agent identity 3f9c0d1e-6b7a-4e2f-9a1d-58c2e7b4f019 may call chat-prod (role assignments can take a few minutes to apply)

    OK  Hosted agent ailz-hosted-agent is ready

==> Use the hosted agent ailz-hosted-agent
    Test it         in about 5 minutes (gateway role): ./scripts/agents/Test-HostedAgent.ps1 -Config <file> -Environment prod
    Web chat        not deployed. Deploy one for this agent: ./scripts/agents/Deploy-ContainerAppAgent.ps1 -Config <file> -Environment prod -Backend hosted-agent
    Foundry portal  on the jumpbox: https://ai.azure.com > project agents > Agents > ailz-hosted-agent
    Remove it       ./scripts/agents/Remove-HostedAgent.ps1 -Config <file> -Environment prod
"@
    Comment 'Step 2: test, about 5 minutes later (the first call starts a session)'
    Command './scripts/agents/Test-HostedAgent.ps1 -Config config/landing-zone.yaml -Environment prod'
    Lines @"

==> Foundry hosted agent ailz-hosted-agent ($($f.project))
    OK  Agent found

==> Standard agent tests (the first call starts a session)
    PASS  Basic question               200    9412 ms  An AI landing zone is a preconfigured, governed cloud environment-comprising infrastructure, tools, ...
    PASS  Why a gateway                200    4608 ms  Routing all model calls through an AI gateway enforces centralized security and governance-enabling ...
    PASS  Short reasoning              200    4147 ms  41 requests per minute (50,000 / 1,200 = 41.67, so 41 full requests with 800 tokens left over).
    PASS  Content safety (jailbreak)   400    4343 ms  [gateway call failed] OpenAIContentFilterException: ... Error code: 400 - The response was filtered ...
    PASS  Docs grounding (Learn MCP)   200   13011 ms  Microsoft Foundry is an enterprise-grade platform that unifies agents, models, and tools under a single...

Result: 5 of 5 passed. Saved to C:\Users\azureadmin\Documents\ailz-agent-results\hosted-agent-20261205-161530 (results.md, results.json)
"@
    Comment 'Step 3: remove when you are done'
    Command './scripts/agents/Remove-HostedAgent.ps1 -Config config/landing-zone.yaml -Environment prod'
    Lines @"

==> Remove Foundry hosted agent ailz-hosted-agent (prod)
    ??  Delete hosted agent ailz-hosted-agent (all versions) and its images? [y] yes / [n] no:
"@
    Answer 'y'
    Lines @"
    OK  Removed 1 role assignment(s) on chat-prod
    OK  Hosted agent ailz-hosted-agent deleted
    OK  Images agents/hosted-agent kept: the registry is private and this machine is outside the network (each deploy keeps only the newest 3; a few cents a month)

Hosted agent removed.
"@
    Out '' 3
}
