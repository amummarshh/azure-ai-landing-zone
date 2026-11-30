<#
.SYNOPSIS
Draws docs/media/delete-sequence.svg: what Remove-LandingZone.ps1 -All does after you confirm, step by step, on this
landing zone's resource groups (from its -WhatIf preview). A simulation of the script's order, not a recording:
nothing was deleted to make it. Opacity-only CSS animation, so GitHub plays it as an image.
#>
param([double]$SecondsPerStep = 8)
$ErrorActionPreference = 'Stop'
$out = (Resolve-Path "$PSScriptRoot/../../docs/media").Path + '/delete-sequence.svg'
$inv = [Globalization.CultureInfo]::InvariantCulture
function F([double]$n) { $n.ToString('0.###', $inv) }
function Esc([string]$s) { "$s".Replace('&', '&amp;').Replace('<', '&lt;').Replace('>', '&gt;') }

$steps = @(
    @{ title = 'The landing zone before removal'; l1 = 'Connectivity subscription: hub, shared AI Gateway, monitoring. Landing zone subscription: dev and prod, three resource groups each.'; l2 = 'The script first lists all of it (the -WhatIf preview) and asks you to confirm.' }
    @{ title = 'Step 1 · What the landing zone added outside its resource groups'; l1 = 'For each environment: its hub peering, its link in the 9 private DNS zones, its aliases and model provider on the shared gateway, its budget.'; l2 = 'These live in the hub and gateway resource groups, so they are removed one by one first.' }
    @{ title = 'Step 2 · Foundry, data and operations resource groups'; l1 = 'The -ai and -ops groups of every environment are deleted in parallel: Foundry, Cosmos DB, AI Search, Storage, Key Vault, identities.'; l2 = 'Deleted Foundry accounts are only soft-deleted: they keep their names and still hold the agent subnet.' }
    @{ title = 'Step 3 · Purge the Foundry accounts'; l1 = 'The soft-deleted models and agents accounts are purged.'; l2 = 'Until the agents account is purged, Agent Service keeps a service association link (legionservicelink) on snet-agent.' }
    @{ title = 'Step 4 · Wait until the agent subnet is released'; l1 = 'The script checks snet-agent every minute until its legionservicelink is gone (it waits up to 90 minutes).'; l2 = 'Deleting the network before this point fails: this is the step that makes the order matter.' }
    @{ title = 'Step 5 · Network, then gateway, hub and monitoring'; l1 = 'The spokes'' -network groups go, then (with -All) the shared AI Gateway, the hub with its firewall and DNS zones, and monitoring.'; l2 = 'With -Environment dev the script stops after dev''s network: the hub, the gateway and monitoring stay.' }
    @{ title = 'Step 6 · Clean state'; l1 = 'Soft-deleted Key Vaults are purged and the deployment records deleted, so every name can be reused by a new deployment.'; l2 = 'Never deleted: anything marked existing in your configuration. Real duration: 20 to 45 minutes.' }
)
$W = 1280; $H = 720; $T = $SecondsPerStep * $steps.Count + 3
function S([int]$k) { $SecondsPerStep * $k }   # start time of step k
$css = [System.Text.StringBuilder]::new(); $svg = [System.Text.StringBuilder]::new(); $script:n = 0
function During([double]$t0, [double]$t1) {
    $script:n++; $c = "w$($script:n)"
    $null = $css.Append("@keyframes $c{0%,$(F ($t0 / $T * 100))%{opacity:0}$(F (($t0 + 0.4) / $T * 100))%,$(F ($t1 / $T * 100))%{opacity:1}$(F (($t1 + 0.4) / $T * 100))%,100%{opacity:0}}.$c{opacity:0;animation:$c $(F $T)s linear infinite}")
    return $c
}
function Until([double]$t1) {   # visible from the start until t1 (fades out over 0.6 s)
    $script:n++; $c = "u$($script:n)"
    $null = $css.Append("@keyframes $c{0%,$(F ($t1 / $T * 100))%{opacity:1}$(F (($t1 + 0.6) / $T * 100))%,99%{opacity:0}100%{opacity:1}}.$c{animation:$c $(F $T)s linear infinite}")
    return $c
}
# A resource group box that is deleted at time $gone: normal until then, then a dashed "deleted" ghost
function Add-RgBox([double]$x, [double]$y, [double]$w, [double]$h, [string]$name, [string[]]$items, [string]$cls, [double]$gone) {
    $u = Until $gone; $g = During $gone $T
    $null = $svg.Append("<g class=""$u""><rect class=""rg $cls"" x=""$x"" y=""$y"" width=""$w"" height=""$h"" rx=""8""/><text class=""rgn"" x=""$($x + 12)"" y=""$($y + 22)"">$(Esc $name)</text>")
    $iy = $y + 44; foreach ($i in $items) { $null = $svg.Append("<text class=""it"" x=""$($x + 12)"" y=""$iy"">$(Esc $i)</text>"); $iy += 19 }
    $null = $svg.Append("</g><g class=""$g""><rect class=""ghost"" x=""$x"" y=""$y"" width=""$w"" height=""$h"" rx=""8""/><text class=""gn"" x=""$($x + 12)"" y=""$($y + 22)"">$(Esc $name)</text><text class=""gd"" x=""$($x + $w / 2)"" y=""$($y + $h / 2 + 12)"" text-anchor=""middle"">deleted</text></g>")
}
function Chip([double]$x, [double]$y, [string]$text, [string]$cls, [double]$gone) { $u = Until $gone; $w = 14 + 7.3 * $text.Length; $null = $svg.Append("<g class=""$u""><rect class=""chip $cls"" x=""$x"" y=""$y"" width=""$w"" height=""22"" rx=""11""/><text class=""ct2"" x=""$($x + 7)"" y=""$($y + 15)"">$(Esc $text)</text></g>"); return $w }

# Frame
$null = $svg.Append("<rect width=""$W"" height=""$H"" class=""bg""/>")
$null = $svg.Append("<text class=""h1"" x=""28"" y=""40"">Remove-LandingZone.ps1 -All: what happens after you confirm</text><text class=""sub"" x=""28"" y=""62"">A simulation of the script's steps on this landing zone's resource groups (nothing was deleted to make it)</text>")
# Step track
for ($k = 1; $k -lt $steps.Count; $k++) {
    $x = 28 + ($k - 1) * 205
    $null = $svg.Append("<rect class=""trk"" x=""$x"" y=""76"" width=""195"" height=""26"" rx=""13""/><text class=""trkt"" x=""$($x + 97)"" y=""94"" text-anchor=""middle"">$k · $(Esc (@('Outside items', 'Foundry and data', 'Purge Foundry', 'Wait for subnet', 'Network, hub', 'Clean state')[$k - 1]))</text>")
    $c = During (S $k) (S ($k + 1)); $null = $svg.Append("<rect class=""trkon $c"" x=""$x"" y=""76"" width=""195"" height=""26"" rx=""13""/><text class=""trkton $c"" x=""$($x + 97)"" y=""94"" text-anchor=""middle"">$k · $(Esc (@('Outside items', 'Foundry and data', 'Purge Foundry', 'Wait for subnet', 'Network, hub', 'Clean state')[$k - 1]))</text>")
}
# Subscriptions
$null = $svg.Append("<text class=""subn"" x=""28"" y=""128"">Connectivity subscription</text><text class=""subn"" x=""28"" y=""318"">Landing zone subscription</text>")
# Hub row (deleted in step 5)
$t5 = S 5; $t5b = $t5 + 3; $t5c = $t5 + 5
Add-RgBox 28 136 400 156 'rg-hub-eus2' @('Hub VNet, Azure Firewall, Bastion', '9 private DNS zones', 'gateway subnet snet-aigw') 'hub' $t5c
Add-RgBox 448 136 400 156 'rg-ailz-aigw-eus2' @('AI Gateway aigw-ailz-eus2', 'backend identity, MCP server learn') 'gw' $t5b
Add-RgBox 868 136 384 156 'rg-ailz-monitor-eus2' @('Log Analytics, Application Insights', 'dashboard, 3 workbooks, alerts') 'mon' $t5c
# Step 1 items on the hub and gateway
$t1 = S 1 + 3.5
$null = $svg.Append("<g class=""$(Until $t1)""><text class=""lnk"" x=""40"" y=""262"">peer-to-vnet-ailz-dev-eus2, peer-to-vnet-ailz-prod-eus2</text><text class=""lnk"" x=""40"" y=""281"">DNS links link-vnet-ailz-dev-eus2, -prod-eus2 (x 9 zones)</text></g>")
$cx = 460; foreach ($a in 'chat-dev', 'test-*-dev', 'chat-prod', 'foundry-dev', 'foundry-prod') { $cx += (Chip $cx 254 $a 'al' $t1) + 6 }
# Peering lines hub -> spokes
$null = $svg.Append("<g class=""$(Until $t1)""><path class=""peer"" d=""M228,292 L228,330 L330,330 L330,344""/><path class=""peer"" d=""M228,292 L228,330 L950,330 L950,344""/></g>")
# Environments (deleted: -ai and -ops in step 2, -network in step 5)
$t2 = S 2 + 3; $t5a = $t5 + 1
foreach ($env in @(@{ n = 'dev'; x = 28 }, @{ n = 'prod'; x = 650 })) {
    $x = $env.x; $e = $env.n
    $null = $svg.Append("<rect class=""envb"" x=""$x"" y=""344"" width=""602"" height=""262"" rx=""10""/><text class=""envn"" x=""$($x + 14)"" y=""366"">$e</text>")
    Add-RgBox ($x + 12) 376 280 104 "rg-ailz-$e-eus2-network" @("vnet-ailz-$e-eus2", 'snet-agent, snet-pe, jumpbox') 'net' $t5a
    Add-RgBox ($x + 310) 376 280 104 "rg-ailz-$e-eus2-ai" @("Foundry: models, agents", 'Cosmos DB, AI Search, Storage, Key Vault') 'ai' $t2
    Add-RgBox ($x + 310) 492 280 104 "rg-ailz-$e-eus2-ops" @('identities, Application Insights') 'ops' $t2
    # snet-agent lock: present until the subnet is released (end of step 4)
    $t4 = S 4 + 4
    $null = $svg.Append("<g class=""$(Until $t4)""><rect class=""lock"" x=""$($x + 12)"" y=""492"" width=""280"" height=""104"" rx=""8""/><text class=""lockt"" x=""$($x + 26)"" y=""518"">snet-agent is held by</text><text class=""lockc"" x=""$($x + 26)"" y=""540"">legionservicelink</text><text class=""lockt"" x=""$($x + 26)"" y=""562"">(Agent Service) until the agents</text><text class=""lockt"" x=""$($x + 26)"" y=""582"">Foundry account is purged</text></g>")
    $null = $svg.Append("<g class=""$(During $t4 $t5a)""><rect class=""free"" x=""$($x + 12)"" y=""492"" width=""280"" height=""104"" rx=""8""/><text class=""freet"" x=""$($x + 26)"" y=""540"">snet-agent released</text><text class=""lockt"" x=""$($x + 26)"" y=""562"">the network can be deleted now</text></g>")
    # Soft-deleted Foundry accounts between step 2 and the purge (step 3)
    $t3 = S 3 + 3
    $null = $svg.Append("<g class=""$(During $t2 $t3)""><rect class=""soft"" x=""$($x + 322)"" y=""436"" width=""256"" height=""36"" rx=""6""/><text class=""softt"" x=""$($x + 334)"" y=""459"">soft-deleted: Foundry models, agents</text></g>")
    $null = $svg.Append("<g class=""$(During $t3 ($t3 + 3))""><text class=""purged"" x=""$($x + 334)"" y=""459"">purged</text></g>")
    # Budget chip
    $null = Chip ($x + 400) 352 "budget-ailz-$e-eus2-ai" 'bud' $t1
}
# Caption
$cap = $H - 98
$null = $svg.Append("<rect class=""cap"" x=""28"" y=""$cap"" width=""$($W - 56)"" height=""86"" rx=""8""/>")
for ($k = 0; $k -lt $steps.Count; $k++) {
    $c = During (S $k) $(if ($k -eq $steps.Count - 1) { $T - 0.5 } else { S ($k + 1) })
    $null = $svg.Append("<g class=""$c""><text class=""capt"" x=""46"" y=""$($cap + 28)"">$(Esc $steps[$k].title)</text><text class=""capb"" x=""46"" y=""$($cap + 52)"">$(Esc $steps[$k].l1)</text><text class=""capb"" x=""46"" y=""$($cap + 74)"">$(Esc $steps[$k].l2)</text></g>")
}
$style = @"
.bg{fill:#f7f8fb}.h1{font:700 22px 'Segoe UI',sans-serif;fill:#17202e}.sub{font:13px 'Segoe UI',sans-serif;fill:#6b778c}
.trk{fill:#e9edf3}.trkt{font:600 12px 'Segoe UI',sans-serif;fill:#6b778c}.trkon{fill:#bf3434}.trkton{font:600 12px 'Segoe UI',sans-serif;fill:#fff}
.subn{font:600 13px 'Segoe UI',sans-serif;fill:#46536a}
.rg{stroke-width:1.5}.hub{fill:#e9ebfb;stroke:#4453c4}.gw{fill:#ddf3f0;stroke:#0b8f80}.mon{fill:#fff;stroke:#c9d1de}.net{fill:#e2eef9;stroke:#2373b8}.ai{fill:#fff;stroke:#2373b8}.ops{fill:#fff;stroke:#c9d1de}
.rgn{font:600 14px Consolas,monospace;fill:#17202e}.it{font:13px 'Segoe UI',sans-serif;fill:#46536a}
.ghost{fill:#f7f8fb;stroke:#c9d1de;stroke-width:1.5;stroke-dasharray:6 5}.gn{font:600 14px Consolas,monospace;fill:#b4bfd0;text-decoration:line-through}.gd{font:600 15px 'Segoe UI',sans-serif;fill:#bf3434}
.envb{fill:none;stroke:#c9d1de;stroke-dasharray:4 4}.envn{font:700 15px 'Segoe UI',sans-serif;fill:#2373b8}
.chip{stroke-width:1}.al{fill:#ddf3f0;stroke:#0b8f80}.bud{fill:#faeedd;stroke:#b5620f}.ct2{font:12px Consolas,monospace;fill:#17202e}
.lnk{font:12px Consolas,monospace;fill:#4453c4}.peer{stroke:#4453c4;stroke-width:2;stroke-dasharray:6 5;fill:none}
.lock{fill:#fbe5e5;stroke:#bf3434;stroke-width:1.5}.lockt{font:13px 'Segoe UI',sans-serif;fill:#46536a}.lockc{font:700 15px Consolas,monospace;fill:#bf3434}
.free{fill:#e0f2e8;stroke:#23824f;stroke-width:1.5}.freet{font:700 15px 'Segoe UI',sans-serif;fill:#23824f}
.soft{fill:#faeedd;stroke:#b5620f}.softt{font:600 13px 'Segoe UI',sans-serif;fill:#8a4a0c}.purged{font:700 15px 'Segoe UI',sans-serif;fill:#23824f}
.cap{fill:#fff;stroke:#bf3434;stroke-width:1.5}.capt{font:700 17px 'Segoe UI',sans-serif;fill:#17202e}.capb{font:14px 'Segoe UI',sans-serif;fill:#46536a}
"@
$doc = "<svg xmlns=""http://www.w3.org/2000/svg"" viewBox=""0 0 $W $H"" width=""$W"" height=""$H"">`n<title>Delete: the order Remove-LandingZone.ps1 follows</title>`n<style>$style$($css.ToString())</style>`n$($svg.ToString())`n</svg>`n"
Set-Content -Path $out -Value $doc -NoNewline -Encoding utf8
Write-Host "Wrote $out ($([math]::Round((Get-Item $out).Length / 1KB)) KB, $($steps.Count) steps, $(F $T) s loop)"
