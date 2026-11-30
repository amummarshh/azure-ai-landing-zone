<#
.SYNOPSIS
Draws docs/media/operate-changes.svg: the eight common changes of docs/07-operate.md, one after the other. For each:
the configuration lines to change (as a diff of config/landing-zone.yaml), the commands of the change loop
(pre-check, -WhatIf, deploy, smoke test) and the result. Every configuration change shown was validated with the
offline pre-check on a copy of this landing zone's configuration (2026-11-30). Opacity-only CSS animation, so GitHub
plays it as an image.
#>
param([double]$SecondsPerChange = 11)
$ErrorActionPreference = 'Stop'
$out = (Resolve-Path "$PSScriptRoot/../../docs/media").Path + '/operate-changes.svg'
$inv = [Globalization.CultureInfo]::InvariantCulture
function F([double]$n) { $n.ToString('0.###', $inv) }
function Esc([string]$s) { "$s".Replace('&', '&amp;').Replace('<', '&lt;').Replace('>', '&gt;') }

$pc = './scripts/Test-LandingZoneConfig.ps1 -Config config/landing-zone.yaml'
$dl = './scripts/Deploy-LandingZone.ps1 -Config config/landing-zone.yaml'
$st = './scripts/Invoke-SmokeTest.ps1 -Config config/landing-zone.yaml'
# Diff lines: ' ' context, '+' added, '-' removed
$changes = @(
    @{ title = 'Give an app team access'; path = 'environments.dev.access'
        diff = @(' environments:', '   dev:', '     access:', '       runtimePrincipals:', '         - { objectId: "${env:AILZ_OPERATOR_OBJECT_ID}", type: User }', '+        - { objectId: "9f1c2b3a-4d5e-4f60-8a71-b2c3d4e5f607", type: Group }  # app team')
        cmds = @($pc, "$dl -Environment dev -Layer environments -WhatIf", "$dl -Environment dev -Layer environments", "$st -Environment dev")
        result = 'The group gets AI Gateway Models User on the dev aliases, Tools User on the MCP servers, and Foundry User on the dev agents project.' }
    @{ title = 'Change limits or budgets'; path = 'environments.dev.governance'
        diff = @('   dev:', '     governance:', '-      tokensPerMinutePerCaller: 20000', '+      tokensPerMinutePerCaller: 40000', '       tokensPerDayPerCaller: 1000000', '-      costPerCallerPerDay: "5"', '+      costPerCallerPerDay: "10"', '-      monthlyBudget: 1500', '+      monthlyBudget: 2500')
        cmds = @($pc, "$dl -Environment dev -Layer environments -WhatIf", "$dl -Environment dev -Layer environments")
        result = 'New per-caller limits on the dev aliases; the dev budget alerts at 80 % of 2,500. Gateway-wide limits: aiGateway.baseline, then -Layer platform,postdeploy.' }
    @{ title = 'Add model capacity'; path = 'environments.dev.foundry.models.primary'
        diff = @('     foundry:', '       models:', '-        primary:  { deploymentName: gpt-5-mini, ..., skuName: GlobalStandard, capacity: 50 }', '+        primary:  { deploymentName: gpt-5-mini, ..., skuName: GlobalStandard, capacity: 100 }')
        cmds = @("$pc  # quota first", "$dl -Environment dev -Layer environments -WhatIf", "$dl -Environment dev -Layer environments")
        result = 'The primary deployment goes from 50K to 100K tokens per minute. The pre-check fails early if the subscription has no quota left.' }
    @{ title = 'Change the model behind chat'; path = 'environments.dev.foundry.models.primary'
        diff = @('       models:', '-        primary:  { deploymentName: gpt-5-mini, modelName: gpt-5-mini, modelVersion: "2025-08-07", ... }', '+        primary:  { deploymentName: gpt-5,      modelName: gpt-5,      modelVersion: "2025-08-07", ... }')
        cmds = @("$pc  # region, quota", "$dl -Environment dev -Layer environments -WhatIf", "$dl -Environment dev -Layer environments", "$st -Environment dev")
        result = 'chat-dev now routes to gpt-5. Apps and agents keep calling chat-dev: nothing changes on their side.' }
    @{ title = 'Add an MCP server'; path = 'aiGateway.mcpServers'
        diff = @(' aiGateway:', '   mcpServers:', '     - name: learn', '       ...', '+    - name: contoso-docs', '+      displayName: Contoso documentation', '+      namespace: docs', '+      url: https://mcp.contoso.com/docs/mcp', '+      allowedTools: ["search_*"]', '+      blockedTools: []')
        cmds = @($pc, "$dl -Layer platform -WhatIf  # shared gateway", "$dl -Layer platform")
        result = 'Its tools appear as docs_<tool>, only those matching search_*. Callers in runtimePrincipals can use them (Tools User).' }
    @{ title = 'Add an environment'; path = 'environments.test'
        diff = @(' environments:', '   test:', '-    enabled: false', '+    enabled: true', '+    subscriptionId: ${env:AILZ_CORP_SUBSCRIPTION_ID}', '+    region: eastus2', '+    spoke: { mode: new, addressSpace: 10.12.0.0/21 }', '+    foundry:', '+      models: { primary: {...}, failover: {...}, embeddings: {...} }')
        cmds = @("$pc  # address overlap, quota", "$dl -Layer connectivity  # firewall: allow the new spoke", "$dl -Environment test -Layer environments,postdeploy", "$dl -Layer insights  # dashboard and alerts", "$st -Environment test")
        result = 'A new spoke with its own Foundry for models and agents, aliases chat-test and its roles. The pre-check refuses a block without models.' }
    @{ title = 'Remove an environment'; path = 'environments.test'
        diff = @('   test:', '-    enabled: true', '+    enabled: false')
        cmds = @('./scripts/Remove-LandingZone.ps1 -Config config/landing-zone.yaml -Environment test', "$dl -Layer insights  # drop its tiles and alerts")
        result = 'AI resources first, Foundry purged, the agent subnet released, then the spoke. See the Delete guide for the order.' }
    @{ title = 'Turn on the gateway IP filter'; path = 'aiGateway.baseline'
        diff = @(' aiGateway:', '   baseline:', '-    allowedClientCidrs: []', '+    allowedClientCidrs: ["203.0.113.0/24", "<hub firewall public IP>/32"]')
        cmds = @($pc, "$dl -Layer platform,postdeploy -WhatIf", "$dl -Layer platform,postdeploy", "$st -Environment dev")
        result = 'Only those addresses reach the gateway. Agents call it through the hub firewall, so include the firewall''s public IP.' }
)

$W = 1280; $H = 720
$introEnd = 4.0; $T = $introEnd + $SecondsPerChange * $changes.Count + 4
$css = [System.Text.StringBuilder]::new(); $svg = [System.Text.StringBuilder]::new(); $script:n = 0
function During([double]$t0, [double]$t1) {
    $script:n++; $c = "d$($script:n)"
    $null = $css.Append("@keyframes $c{0%,$(F ($t0 / $T * 100))%{opacity:0}$(F (($t0 + 0.01) / $T * 100))%,$(F ($t1 / $T * 100))%{opacity:1}$(F (($t1 + 0.01) / $T * 100))%,100%{opacity:0}}.$c{opacity:0;animation:$c $(F $T)s linear infinite}")
    return $c
}

# Static frame
$null = $svg.Append("<rect width=""$W"" height=""$H"" class=""bg""/>")
$null = $svg.Append("<text class=""h1"" x=""28"" y=""42"">Operate: every change is the same loop</text>")
$steps = @('1  Edit config/landing-zone.yaml', '2  Pre-check', '3  Preview (-WhatIf)', '4  Deploy the layer', '5  Smoke test')
$sx = 28; $sw = 236
for ($i = 0; $i -lt $steps.Count; $i++) {
    $x = $sx + $i * ($sw + 12)
    $null = $svg.Append("<rect class=""step"" x=""$x"" y=""60"" width=""$sw"" height=""38"" rx=""6""/><text class=""stept"" x=""$($x + 14)"" y=""84"">$(Esc $steps[$i])</text>")
    if ($i -lt $steps.Count - 1) { $null = $svg.Append("<path class=""arr"" d=""M$($x + $sw + 1),79 l9,0 m-4,-4 l4,4 l-4,4""/>") }
}
# Left: list of changes
$null = $svg.Append("<text class=""lh"" x=""28"" y=""134"">I want to...</text>")
for ($i = 0; $i -lt $changes.Count; $i++) { $null = $svg.Append("<text class=""li"" x=""40"" y=""$(166 + 38 * $i)"">$(Esc $changes[$i].title)</text>") }
# Panels
$null = $svg.Append("<rect class=""ed"" x=""300"" y=""116"" width=""952"" height=""300"" rx=""8""/><rect class=""edh"" x=""300"" y=""116"" width=""952"" height=""30"" rx=""8""/><rect class=""edh"" x=""300"" y=""132"" width=""952"" height=""14""/>")
$null = $svg.Append("<text class=""edt"" x=""316"" y=""136"">config/landing-zone.yaml</text>")
$null = $svg.Append("<rect class=""rn"" x=""300"" y=""428"" width=""952"" height=""176"" rx=""8""/><text class=""rnh"" x=""316"" y=""452"">Then run</text>")
$null = $svg.Append("<rect class=""res"" x=""28"" y=""616"" width=""1224"" height=""80"" rx=""8""/>")

# Intro
$c = During 0 $introEnd
$null = $svg.Append("<g class=""$c""><text class=""big"" x=""320"" y=""240"">Edit one file, check it, preview, deploy only the layer that changed, test.</text><text class=""big2"" x=""320"" y=""276"">Eight common changes follow, with the exact lines and commands.</text>")
$null = $svg.Append("<text class=""rt"" x=""44"" y=""648"">Each change below was validated with the pre-check on this landing zone's configuration.</text><text class=""rb"" x=""44"" y=""674"">Re-run only the layer that changed: a full deployment is never needed for these.</text></g>")

for ($k = 0; $k -lt $changes.Count; $k++) {
    $ch = $changes[$k]; $a = $introEnd + $SecondsPerChange * $k; $b = $a + $SecondsPerChange
    $c = During $a $b
    $null = $svg.Append("<g class=""$c"">")
    $null = $svg.Append("<rect class=""sel"" x=""28"" y=""$(146 + 38 * $k)"" width=""258"" height=""30"" rx=""5""/><text class=""lisel"" x=""40"" y=""$(166 + 38 * $k)"">$(Esc $ch.title)</text>")
    $null = $svg.Append("<text class=""edp"" x=""1236"" y=""136"" text-anchor=""end"">$(Esc $ch.path)</text>")
    $y = 176
    foreach ($l in $ch.diff) {
        $mark = $l.Substring(0, 1); $txt = $l.Substring(1)
        if ($mark -eq '+') { $null = $svg.Append("<rect class=""add"" x=""301"" y=""$($y - 17)"" width=""950"" height=""24""/>") }
        if ($mark -eq '-') { $null = $svg.Append("<rect class=""del"" x=""301"" y=""$($y - 17)"" width=""950"" height=""24""/>") }
        $cls = switch ($mark) { '+' { 'ca' } '-' { 'cd' } default { 'cc' } }
        $null = $svg.Append("<text class=""gm $cls"" x=""314"" y=""$y"">$(if ($mark -ne ' ') { $mark })</text><text class=""code $cls"" x=""334"" y=""$y"" xml:space=""preserve"">$(Esc $txt)</text>")
        $y += 26
    }
    $y = 482
    foreach ($cmd in $ch.cmds) { $null = $svg.Append("<text class=""cmd"" x=""316"" y=""$y"" xml:space=""preserve""><tspan class=""ps"">PS&gt; </tspan>$(Esc $cmd)</text>"); $y += 28 }
    $null = $svg.Append("<text class=""rt"" x=""44"" y=""646"">$($k + 1) / $($changes.Count) · $(Esc $ch.title)</text><text class=""rb"" x=""44"" y=""674"">$(Esc $ch.result)</text>")
    $null = $svg.Append('</g>')
}
$c = During ($T - 4) $T
$null = $svg.Append("<g class=""$c""><text class=""rt"" x=""44"" y=""648"">After any change: run the smoke tests, then check the dashboard.</text><text class=""rb"" x=""44"" y=""674"">The pre-check and -WhatIf make every change safe to review before anything is touched.</text></g>")

$style = @"
.bg{fill:#f7f8fb}.h1{font:700 24px 'Segoe UI',sans-serif;fill:#17202e}
.step{fill:#fff;stroke:#0b8f80;stroke-width:1.5}.stept{font:600 14px 'Segoe UI',sans-serif;fill:#0b6f64}.arr{stroke:#0b8f80;stroke-width:2;fill:none}
.lh{font:700 16px 'Segoe UI',sans-serif;fill:#17202e}.li{font:15px 'Segoe UI',sans-serif;fill:#46536a}
.sel{fill:#0b8f80}.lisel{font:600 15px 'Segoe UI',sans-serif;fill:#fff}
.ed{fill:#1e1e1e}.edh{fill:#2d2d30}.edt{font:13px 'Segoe UI',sans-serif;fill:#cccccc}.edp{font:12px Consolas,monospace;fill:#9cdcfe}
.code{font:15px Consolas,'Cascadia Mono',monospace}.gm{font:700 15px Consolas,monospace}
.cc{fill:#d4d4d4}.ca{fill:#b5f0c0}.cd{fill:#ffb3b3}.add{fill:#1f3d26}.del{fill:#4a1f1f}
.rn{fill:#0c1220}.rnh{font:600 13px 'Segoe UI',sans-serif;fill:#8592a8}.cmd{font:13px Consolas,'Cascadia Mono',monospace;fill:#e8edf5}.ps{fill:#3fcfbd;font-weight:700}
.res{fill:#fff;stroke:#0b8f80;stroke-width:1.5}.rt{font:700 17px 'Segoe UI',sans-serif;fill:#17202e}.rb{font:15px 'Segoe UI',sans-serif;fill:#46536a}
.big{font:600 19px 'Segoe UI',sans-serif;fill:#e8edf5}.big2{font:16px 'Segoe UI',sans-serif;fill:#b4bfd0}
"@
$doc = "<svg xmlns=""http://www.w3.org/2000/svg"" viewBox=""0 0 $W $H"" width=""$W"" height=""$H"">`n<title>Operate: the eight common changes</title>`n<style>$style$($css.ToString())</style>`n$($svg.ToString())`n</svg>`n"
Set-Content -Path $out -Value $doc -NoNewline -Encoding utf8
Write-Host "Wrote $out ($([math]::Round((Get-Item $out).Length / 1KB)) KB, $($changes.Count) changes, $(F $T) s loop)"
