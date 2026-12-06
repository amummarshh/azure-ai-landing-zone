<#
.SYNOPSIS
Draws the two web chat pictures from the real page (agents/container-app-agent/static/index.html), as you see it in
Edge on the jumpbox, filled with answers from real runs against a landing zone's AI Gateway, and captured with headless
Edge. Timings are rounded.

  docs/media/agents-webchat.png          the hosted agent's web chat (scenario 1): talks to the hosted agent
  docs/media/agents-webchat-builtin.png  the Container App agent's web chat (scenario 2): its own agent, chat-prod

.EXAMPLE
./tools/recordings/New-WebChatPicture.ps1
#>
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path "$PSScriptRoot/../..").Path
$page = Get-Content "$root/agents/container-app-agent/static/index.html" -Raw
$edge = @("${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe", "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $edge) { throw 'Microsoft Edge not found.' }

$pictures = @(
    @{
        file  = 'agents-webchat.png'
        label = 'hosted agent ailz-hosted-agent'
        turns = @(
            @{ q = 'What is Microsoft Foundry? Answer in two sentences and end with the Microsoft Learn URL you used.'
                a = 'Microsoft Foundry is an enterprise-grade platform that unifies agents, models, and tools under a single Azure resource model and provides built-in capabilities like tracing, monitoring, evaluations, role-based access control, networking, and policies. It offers multiple developer surfaces-portal, SDKs, Azure Developer CLI, and VS Code extensions-so teams can explore, build, test, and deploy generative AI applications at scale. https://learn.microsoft.com/azure/foundry/what-is-foundry'
                ms = 13000 }
            @{ q = 'Remember this code word for later: AZURE-LANTERN. Reply only with OK.'; a = 'OK'; ms = 5000 }
            @{ q = 'What was the code word I asked you to remember?'; a = 'AZURE-LANTERN'; ms = 6000 }
        )
    }
    @{
        file  = 'agents-webchat-builtin.png'
        label = 'chat-prod'
        turns = @(
            @{ q = 'Do you know about MS Foundry?'
                a = 'Yes. Microsoft Foundry is an Azure platform that unifies agents, models, and tools with enterprise features (RBAC, observability, governance) so you can build prompt/hosted agents or call models via portal, SDKs, or CLI. Learn more: https://learn.microsoft.com/azure/foundry/what-is-foundry'
                ms = 14000 }
            @{ q = 'What is Azure Container Apps?'
                a = "Azure Container Apps is a fully managed, serverless platform for running containerized applications without managing the underlying infrastructure. It provides automatic scaling (including scale-to-zero for many workloads), HTTP/TCP ingress, event-driven scaling via KEDA, support for jobs and revisions, Dapr integration for microservices, VNet connectivity, secret management, and built-in logging/monitoring.`n`nhttps://learn.microsoft.com/azure/container-apps/overview"
                ms = 16000 }
        )
    }
)

foreach ($pic in $pictures) {
    $label = $pic.label
    $js = ($pic.turns | ForEach-Object {
            "add($(ConvertTo-Json $_.q), 'user'); add($(ConvertTo-Json $_.a), 'agent', $(ConvertTo-Json "$label · $($_.ms) ms"));"
        }) -join "`n"
    # Offline: no /healthz to ask, so set the header label directly.
    $inject = "<script>document.getElementById('alias').textContent = $(ConvertTo-Json $label);`n$js</script></body>"
    $html = $page.Replace('</body>', $inject)
    $tmp = Join-Path ([IO.Path]::GetTempPath()) "ailz-webchat-$([guid]::NewGuid().ToString('N')).html"
    Set-Content $tmp $html -Encoding utf8
    $out = Join-Path $root "docs/media/$($pic.file)"
    try {
        & $edge --headless=new --disable-gpu --hide-scrollbars --force-device-scale-factor=1 --window-size=900,760 --screenshot="$out" "file:///$($tmp.Replace('\', '/'))" 2>$null | Out-Null
        Start-Sleep -Seconds 2
    } finally { Remove-Item $tmp -ErrorAction SilentlyContinue }
    Write-Host "Wrote $out ($([math]::Round((Get-Item $out).Length / 1KB)) KB)"
}
