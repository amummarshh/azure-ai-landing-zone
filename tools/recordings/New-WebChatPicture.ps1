<#
.SYNOPSIS
Draws docs/media/agents-webchat.png: the real web chat page (agents/container-app-agent/static/index.html) as you see it
in Edge on the jumpbox, talking to the hosted agent. The page is filled with answers from real runs of the hosted agent
against a landing zone's AI Gateway (grounded in Microsoft Learn; conversation memory), then captured with headless
Edge. Timings are rounded.

.EXAMPLE
./tools/recordings/New-WebChatPicture.ps1
#>
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path "$PSScriptRoot/../..").Path
$page = Get-Content "$root/agents/container-app-agent/static/index.html" -Raw
$label = 'hosted agent ailz-hosted-agent'
$turns = @(
    @{ q = 'What is Microsoft Foundry? Answer in two sentences and end with the Microsoft Learn URL you used.'
       a = 'Microsoft Foundry is an enterprise-grade platform that unifies agents, models, and tools under a single Azure resource model and provides built-in capabilities like tracing, monitoring, evaluations, role-based access control, networking, and policies. It offers multiple developer surfaces-portal, SDKs, Azure Developer CLI, and VS Code extensions-so teams can explore, build, test, and deploy generative AI applications at scale. https://learn.microsoft.com/azure/foundry/what-is-foundry'
       ms = 13000 }
    @{ q = 'Remember this code word for later: AZURE-LANTERN. Reply only with OK.'; a = 'OK'; ms = 5000 }
    @{ q = 'What was the code word I asked you to remember?'; a = 'AZURE-LANTERN'; ms = 6000 }
)
$js = ($turns | ForEach-Object {
        "add($(ConvertTo-Json $_.q), 'user'); add($(ConvertTo-Json $_.a), 'agent', $(ConvertTo-Json "$label · $($_.ms) ms"));"
    }) -join "`n"
# Offline: no /healthz to ask, so set the header label directly.
$inject = "<script>document.getElementById('alias').textContent = $(ConvertTo-Json $label);`n$js</script></body>"
$html = $page.Replace('</body>', $inject)
$tmp = Join-Path ([IO.Path]::GetTempPath()) "ailz-webchat-$([guid]::NewGuid().ToString('N')).html"
Set-Content $tmp $html -Encoding utf8
$edge = @("${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe", "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $edge) { throw 'Microsoft Edge not found.' }
$out = Join-Path $root 'docs/media/agents-webchat.png'
try {
    & $edge --headless=new --disable-gpu --hide-scrollbars --force-device-scale-factor=1 --window-size=900,760 --screenshot="$out" "file:///$($tmp.Replace('\', '/'))" 2>$null | Out-Null
    Start-Sleep -Seconds 2
} finally { Remove-Item $tmp -ErrorAction SilentlyContinue }
Write-Host "Wrote $out ($([math]::Round((Get-Item $out).Length / 1KB)) KB)"
