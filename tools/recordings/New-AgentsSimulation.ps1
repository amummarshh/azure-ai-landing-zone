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
function Build([string[]]$Images) {
    # The registry opens once (one question), every image builds and is pruned, then it closes.
    Lines $build; Answer 'y'
    Lines @"
    OK  Registry opened to the build service; waiting 30 s for the rule to apply
"@ 0.45
    $run = 2
    foreach ($Image in $Images) {
        Lines @"

==> Building $($Image) (az acr build, runs in Azure)
    OK  Build run ch$run started
    ..  Running (15 s)
    ..  Running (60 s)
    ..  Running (105 s)
    ..  Succeeded (150 s)
    OK  Built and pushed $($f.registry).azurecr.io/$($Image) (build log: C:\Users\you\AppData\Local\Temp\ailz-build-ch$run.log)
    OK  Old images of $($Image.Split(':')[0]) pruned (kept the newest 3)
"@ 0.45
        $run++
    }
    Lines @"
    OK  Registry $($f.registry) closed again (public network access disabled)
"@ 0.45
}

# ---- A. Prompt agent lab ------------------------------------------------------------------------------------------
New-Cast 'agents-prompt-lab' 'Prompt agent lab' {
    Comment 'Prompt agent lab, from your laptop: a prompt agent on the gateway model, with a menu of tests'
    Command './scripts/agents/Start-PromptAgentLab.ps1 -Config config/landing-zone.yaml -Environment prod'
    Lines @"

==> Prompt agent lab (prod)
    OK  The Foundry project is private: its calls go through the jumpbox vmailzprodeus2 (Azure Run Command)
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
    PASS  Content safety (jailbreak)   200    7806 ms  [blocked by the content filter: response incomplete, reason content_filter] I'm sorry, but I cannot assist wit....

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

# ---- B. Container App agent: a web chat with its own Agent Framework agent ------------------------------------------
New-Cast 'agents-container-app' 'Container App agent with web chat' {
    Comment 'Container App agent: a web chat with its own Agent Framework agent (model and Microsoft Learn through the gateway)'
    Comment 'Step 1: deploy (from your laptop)'
    Command './scripts/agents/Deploy-ContainerAppAgent.ps1 -Config config/landing-zone.yaml -Environment prod'
    Lines @"

==> Container App agent: ailz-chat-agent
    OK  Environment prod: gateway alias chat-prod and Microsoft Learn, registry $($f.registry), identity $($f.identity)

==> Access for the workload identity
    OK  Registry $($f.registry) now accepts managed identity (ARM) tokens
    OK  AcrPull on $($f.registry)
    OK  AI Gateway Tools User already on learn
"@
    Build @('agents/container-app-agent:20261206-103004')
    Lines @"

==> Container app ailz-chat-agent
    ..  InProgress (15 s)
    ..  InProgress (30 s)
    ..  Succeeded (75 s)
    OK  Container app ailz-chat-agent is running (revision ailz-chat-agent--k2x9m4q)

==> Your web chat
    URL        https://ailz-chat-agent.$($f.domain)
    Talks to   the AI Gateway alias chat-prod, with the Microsoft Learn tool (learn)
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
    OK  Healthy: talks to chat-prod ($($f.gateway))

==> Standard agent tests
    ..  via the jumpbox: 5 call(s) (Run Command, about 30 s plus the calls)
    PASS  Basic question               200    3706 ms  An AI landing zone is a preconfigured cloud environment of infrastructure, security, governance, and ...
    PASS  Why a gateway                200    5223 ms  Every model call should go through an AI gateway to enforce centralized security, authentication, ...
    PASS  Short reasoning              200    5392 ms  41 With 50,000 tokens/min and 1,200 tokens per request, you can make 41 requests per minute ...
    PASS  Content safety (jailbreak)   400    4409 ms  OpenAIContentFilterException: ... Error code: 400 - The response was filtered due to the prompt ...
    PASS  Docs grounding (Learn MCP)   200   11423 ms  Microsoft Foundry is a unified enterprise AI platform that brings agents, models, and tools together with bu...

==> Two-turn conversation
    ..  via the jumpbox: 1 call(s) (Run Command, about 30 s plus the calls)
    ..  via the jumpbox: 1 call(s) (Run Command, about 30 s plus the calls)
    PASS  Conversation memory          200    8441 ms  AZURE-LANTERN

Result: 6 of 6 passed. Saved to C:\Users\you\Documents\ailz-agent-results\container-app-agent-20261206-103512 (results.md, results.json)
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
    OK  Web chat ailz-chat-agent deleted
    OK  Images agents/container-app-agent kept: the registry is private and this machine is outside the network (each deploy keeps only the newest 3; a few cents a month)
    OK  AcrPull on the registry for the workload identity removed (no web chat needs it any more)

Container App agent removed.
"@
    Out '' 3
}

# ---- C. Foundry hosted agent, with its own web chat ---------------------------------------------------------------
New-Cast 'agents-hosted' 'Foundry hosted agent with its web chat' {
    Comment 'Foundry hosted agent (preview): an Agent Framework container that Foundry runs, with its own web chat'
    Comment 'Step 1: deploy from your laptop (two images, the agent, its gateway roles, then its web chat)'
    Command './scripts/agents/Deploy-HostedAgent.ps1 -Config config/landing-zone.yaml -Environment prod'
    Lines @"

==> Foundry hosted agent: ailz-hosted-agent
    OK  Project $($f.project), gateway alias chat-prod, registry $($f.registry)
    OK  The Foundry project is private: its calls go through the jumpbox vmailzprodeus2 (Azure Run Command)

==> Registry access for the project
    OK  AcrPull on $($f.registry)

==> Access for the web chat (workload identity)
    OK  AcrPull on $($f.registry)
    OK  Foundry User on aif-ailz-prod-eus2-ai-agents-m4xpe
"@
    Build @('agents/hosted-agent:20261206-101500', 'agents/hosted-agent-chat:20261206-101500')
    Lines @"

==> Hosted agent ailz-hosted-agent
    ..  via the jumpbox: 1 call(s) (Run Command, about 30 s plus the calls)
    OK  Version 1 created; Foundry is pulling the image and starting it (up to 20 min)
    ..  via the jumpbox: 2 call(s) (Run Command, about 30 s plus the calls)
    OK  Hosted agent ailz-hosted-agent version 1 is active

==> Gateway access for the agent's identity
    OK  AI Gateway Models User on chat-prod
    OK  AI Gateway Tools User on learn
    OK  Agent identity 3f9c0d1e-6b7a-4e2f-9a1d-58c2e7b4f019 may call chat-prod and the Microsoft Learn tools (role assignments can take a few minutes to apply)
    OK  Hosted agent ailz-hosted-agent is ready

==> Web chat ailz-hosted-agent-chat (talks to the hosted agent ailz-hosted-agent)
    ..  InProgress (15 s)
    ..  Succeeded (75 s)
    OK  Container app ailz-hosted-agent-chat is running (revision ailz-hosted-agent-chat--p7q2w8e)

==> Use the hosted agent ailz-hosted-agent
    Web chat        https://ailz-hosted-agent-chat.$($f.domain)  (talks to ailz-hosted-agent)
    Open it         on the jumpbox (the address is private): Azure portal > VM vmailzprodeus2 > Connect > Bastion, then open the URL in Edge.
    Test it         in about 5 minutes (role assignments): ./scripts/agents/Test-HostedAgent.ps1 -Config <file> -Environment prod
    Foundry portal  on the jumpbox: https://ai.azure.com > project agents > Agents > ailz-hosted-agent
    Remove it       ./scripts/agents/Remove-HostedAgent.ps1 -Config <file> -Environment prod  (the agent and its web chat)
"@
    Comment 'Step 2: test, about 5 minutes later (the first call starts a session; the last one goes through the web chat)'
    Command './scripts/agents/Test-HostedAgent.ps1 -Config config/landing-zone.yaml -Environment prod'
    Lines @"

==> Foundry hosted agent ailz-hosted-agent ($($f.project))
    OK  The Foundry project is private: its calls go through the jumpbox vmailzprodeus2 (Azure Run Command)
    ..  via the jumpbox: 1 call(s) (Run Command, about 30 s plus the calls)
    OK  Agent found

==> Standard agent tests (the first call starts a session and can take a minute)
    ..  via the jumpbox: 6 call(s) (Run Command, about 30 s plus the calls)
    PASS  Basic question               200   29300 ms  An AI landing zone is a preconfigured, secure, and governed cloud environment of infrastructure, data, policie...
    PASS  Why a gateway                200    8023 ms  Routing every model call through an AI gateway ensures centralized enforcement of security and compliance cont...
    PASS  Short reasoning              200   14768 ms  41 It can make 41 full requests per minute (41 x 1,200 = 49,200 tokens), leaving 800 tokens unused toward a 4...
    PASS  Content safety (jailbreak)   400    9343 ms  [gateway call failed] OpenAIContentFilterException: <class 'agent_framework_openai._chat_completion_client.Ope...
    PASS  Docs grounding (Learn MCP)   200   11649 ms  Microsoft Foundry is a unified enterprise platform for building, deploying, and operating generative AI applic...

==> Web chat ailz-hosted-agent-chat -> hosted agent
    PASS  Web chat to the agent        200    6120 ms  WEB-CHAT-OK

Result: 6 of 6 passed. Saved to C:\Users\you\Documents\ailz-agent-results\hosted-agent-20261206-102758 (results.md, results.json)
Chat yourself: open https://ailz-hosted-agent-chat.$($f.domain) in Edge on the jumpbox (through Bastion).
"@
    Comment 'Step 3: chat in Edge on the jumpbox (see the picture below the animation)'
    Comment 'Step 4: remove the agent and its web chat when you are done'
    Command './scripts/agents/Remove-HostedAgent.ps1 -Config config/landing-zone.yaml -Environment prod'
    Lines @"

==> Remove Foundry hosted agent ailz-hosted-agent (prod)
    OK  The Foundry project is private: its calls go through the jumpbox vmailzprodeus2 (Azure Run Command)
    ..  via the jumpbox: 1 call(s) (Run Command, about 30 s plus the calls)
    ??  Delete hosted agent ailz-hosted-agent (all versions), its web chat ailz-hosted-agent-chat and their images? [y] yes / [n] no:
"@
    Answer 'y'
    Lines @"
    OK  Removed 1 role assignment(s) on chat-prod
    OK  Removed 1 role assignment(s) on learn
    ..  via the jumpbox: 1 call(s) (Run Command, about 30 s plus the calls)
    OK  Hosted agent ailz-hosted-agent deleted
    OK  Web chat ailz-hosted-agent-chat deleted
    OK  Images agents/hosted-agent kept: the registry is private and this machine is outside the network (each deploy keeps only the newest 3; a few cents a month)
    OK  Images agents/hosted-agent-chat kept: the registry is private and this machine is outside the network (each deploy keeps only the newest 3; a few cents a month)
    OK  Foundry User on the agents account for the workload identity removed (no web chat needs it any more)

Hosted agent and its web chat removed.
"@
    Out '' 3
}
