<#
.SYNOPSIS
Draws docs/media/monitor-dashboard.svg: an animated picture of the Azure portal dashboard "AI Landing Zone -
Monitoring", filled with the real results of its tile queries (data/dashboard-7d.json, IDs replaced), followed by a
guided tour that outlines each tile with a caption. Opacity-only CSS animation, so GitHub plays it as an image.

Refresh the data: query every tile of the deployed dashboard over 7 days (see docs/06-monitor.md), save it as
data/dashboard-7d.json, then run this script.
#>
param([double]$SecondsPerTile = 6.5)
$ErrorActionPreference = 'Stop'
$data = Get-Content "$PSScriptRoot/data/dashboard-7d.json" -Raw | ConvertFrom-Json
$out = (Resolve-Path "$PSScriptRoot/../../docs/media").Path + '/monitor-dashboard.svg'
$inv = [Globalization.CultureInfo]::InvariantCulture
function F([double]$n) { $n.ToString('0.##', $inv) }
function Esc([string]$s) { "$s".Replace('&', '&amp;').Replace('<', '&lt;').Replace('>', '&gt;') }

$W = 1440; $H = 1010
$css = [System.Text.StringBuilder]::new(); $svg = [System.Text.StringBuilder]::new()
$script:anim = 0

# ---- Timeline ---------------------------------------------------------------------------------------------------
$tour = [System.Collections.Generic.List[object]]::new()   # tile tour stops, filled while drawing
$appearEnd = 6.0                                           # tiles fade in during the first seconds
function AppearAt([double]$t) {   # class that makes an element appear at time t and stay until the loop ends
    $script:anim++; $n = "a$($script:anim)"
    $null = $css.Append("@keyframes $n{0%,$(F ($t / $script:T * 100))%{opacity:0}$(F (($t + 0.4) / $script:T * 100))%,99.5%{opacity:1}100%{opacity:0}}.$n{opacity:0;animation:$n $(F $script:T)s linear infinite}")
    return $n
}
function During([double]$t0, [double]$t1) {   # class visible from t0 to t1 only
    $script:anim++; $n = "d$($script:anim)"
    $null = $css.Append("@keyframes $n{0%,$(F ($t0 / $script:T * 100))%{opacity:0}$(F (($t0 + 0.01) / $script:T * 100))%,$(F ($t1 / $script:T * 100))%{opacity:1}$(F (($t1 + 0.01) / $script:T * 100))%,100%{opacity:0}}.$n{opacity:0;animation:$n $(F $script:T)s linear infinite}")
    return $n
}

# ---- Palette -----------------------------------------------------------------------------------------------------
$colors = @{ dev = '#0078d4'; prod = '#ca5010'; test = '#8764b8'
    '200' = '#107c10'; '400' = '#ca5010'; '401' = '#8764b8'; '403' = '#d13438'; '429' = '#e8a33d'; '500' = '#750b1c'; '404' = '#8a8886'
    Allow = '#107c10'; Deny = '#d13438' }
$fallback = @('#0078d4', '#8764b8', '#00b7c3', '#e8a33d', '#498205')
function ColorFor([string]$k, [int]$i) { if ($colors.ContainsKey($k)) { $colors[$k] } else { $fallback[$i % $fallback.Count] } }

# ---- Drawing helpers -----------------------------------------------------------------------------------------------
function Tile([double]$x, [double]$y, [double]$w, [double]$h, [string]$title, [string]$sub, [double]$t) {
    $c = AppearAt $t
    $null = $svg.Append("<g class=""$c""><rect class=""tile"" x=""$x"" y=""$y"" width=""$w"" height=""$h"" rx=""4""/>")
    $null = $svg.Append("<text class=""tt"" x=""$($x + 14)"" y=""$($y + 24)"">$(Esc $title)</text><text class=""ts"" x=""$($x + 14)"" y=""$($y + 42)"">$(Esc $sub)</text></g>")
}
function TimeLabel([string]$iso) { ([datetime]::Parse($iso, $inv, [Globalization.DateTimeStyles]::AdjustToUniversal)).ToString('MMM d HH:mm', $inv) }

function Columns($tileName, [double]$x, [double]$y, [double]$w, [double]$h, [string]$xCol, [string]$yCol, [string]$split, [double]$t) {
    $rows = @($data.$tileName.rows)
    $px = $x + 46; $py = $y + 56; $pw = $w - 62; $ph = $h - 104
    if (-not $rows.Count) { $c = AppearAt ($t + 0.4); $null = $svg.Append("<text class=""empty $c"" x=""$($x + $w / 2)"" y=""$($y + $h / 2 + 10)"" text-anchor=""middle"">No data in the period</text>"); return }
    $bins = @($rows | ForEach-Object { $_.$xCol } | Sort-Object -Unique)
    $series = @($rows | ForEach-Object { "$($_.$split)" } | Sort-Object -Unique)
    $totals = @{}; foreach ($b in $bins) { $totals[$b] = (@($rows | Where-Object { $_.$xCol -eq $b }) | Measure-Object -Property $yCol -Sum).Sum }
    $max = [math]::Max(1, ($totals.Values | Measure-Object -Maximum).Maximum)
    $c = AppearAt ($t + 0.2)
    $null = $svg.Append("<g class=""$c""><line class=""axis"" x1=""$px"" y1=""$($py + $ph)"" x2=""$($px + $pw)"" y2=""$($py + $ph)""/>")
    $null = $svg.Append("<text class=""ax"" x=""$($px - 6)"" y=""$($py + 8)"" text-anchor=""end"">$(F $max)</text><text class=""ax"" x=""$($px - 6)"" y=""$($py + $ph)"" text-anchor=""end"">0</text></g>")
    $slot = $pw / $bins.Count; $bw = [math]::Min(42, $slot * 0.62)
    for ($i = 0; $i -lt $bins.Count; $i++) {
        $b = $bins[$i]; $bx = $px + $slot * $i + ($slot - $bw) / 2; $acc = 0.0
        $cb = AppearAt ($t + 0.5 + 0.12 * $i)
        $null = $svg.Append("<g class=""$cb"">")
        for ($s = 0; $s -lt $series.Count; $s++) {
            $val = (@($rows | Where-Object { $_.$xCol -eq $b -and "$($_.$split)" -eq $series[$s] }) | Measure-Object -Property $yCol -Sum).Sum
            if (-not $val) { continue }
            $bh = [math]::Max(1.5, $val / $max * $ph); $acc += $bh
            $null = $svg.Append("<rect x=""$(F $bx)"" y=""$(F ($py + $ph - $acc))"" width=""$(F $bw)"" height=""$(F $bh)"" fill=""$(ColorFor $series[$s] $s)""/>")
        }
        if ($bins.Count -le 8 -or $i % [math]::Ceiling($bins.Count / 6) -eq 0) { $null = $svg.Append("<text class=""ax"" x=""$(F ($bx + $bw / 2))"" y=""$($py + $ph + 15)"" text-anchor=""middle"">$(TimeLabel $b)</text>") }
        $null = $svg.Append('</g>')
    }
    $lc = AppearAt ($t + 0.6); $lx = $px
    $null = $svg.Append("<g class=""$lc"">")
    for ($s = 0; $s -lt $series.Count; $s++) {
        $sum = (@($rows | Where-Object { "$($_.$split)" -eq $series[$s] }) | Measure-Object -Property $yCol -Sum).Sum
        $null = $svg.Append("<rect x=""$lx"" y=""$($y + $h - 30)"" width=""10"" height=""10"" fill=""$(ColorFor $series[$s] $s)""/><text class=""lg"" x=""$($lx + 14)"" y=""$($y + $h - 21)"">$(Esc $series[$s]) <tspan class=""lgv"">$(F $sum)</tspan></text>")
        $lx += 24 + 7 * ("$($series[$s]) $(F $sum)").Length
    }
    $null = $svg.Append('</g>')
}

function Lines($tileName, [double]$x, [double]$y, [double]$w, [double]$h, [string]$xCol, [string]$yCol, [string]$split, [double]$t) {
    $rows = @($data.$tileName.rows)
    $px = $x + 46; $py = $y + 56; $pw = $w - 62; $ph = $h - 104
    if (-not $rows.Count) { $c = AppearAt ($t + 0.4); $null = $svg.Append("<text class=""empty $c"" x=""$($x + $w / 2)"" y=""$($y + $h / 2 + 10)"" text-anchor=""middle"">No data in the period</text>"); return }
    $bins = @($rows | ForEach-Object { $_.$xCol } | Sort-Object -Unique)
    $series = @($rows | ForEach-Object { "$($_.$split)" } | Sort-Object -Unique)
    $max = [math]::Max(1, ($rows | Measure-Object -Property $yCol -Maximum).Maximum)
    $c = AppearAt ($t + 0.2)
    $null = $svg.Append("<g class=""$c""><line class=""axis"" x1=""$px"" y1=""$($py + $ph)"" x2=""$($px + $pw)"" y2=""$($py + $ph)""/><line class=""grid"" x1=""$px"" y1=""$py"" x2=""$($px + $pw)"" y2=""$py""/>")
    $null = $svg.Append("<text class=""ax"" x=""$($px - 6)"" y=""$($py + 8)"" text-anchor=""end"">$(F $max)</text><text class=""ax"" x=""$($px - 6)"" y=""$($py + $ph)"" text-anchor=""end"">0</text></g>")
    $slot = if ($bins.Count -gt 1) { $pw / ($bins.Count - 1) } else { 0 }
    for ($s = 0; $s -lt $series.Count; $s++) {
        $pts = @(); for ($i = 0; $i -lt $bins.Count; $i++) {
            $r = @($rows | Where-Object { $_.$xCol -eq $bins[$i] -and "$($_.$split)" -eq $series[$s] })
            if ($r.Count) { $cx = if ($bins.Count -gt 1) { $px + $slot * $i } else { $px + $pw / 2 }; $pts += , @($cx, ($py + $ph - $r[0].$yCol / $max * $ph), $r[0].$yCol) }
        }
        $col = ColorFor $series[$s] $s; $cl = AppearAt ($t + 0.6 + 0.3 * $s)
        $null = $svg.Append("<g class=""$cl"">")
        if ($pts.Count -gt 1) { $null = $svg.Append("<polyline fill=""none"" stroke=""$col"" stroke-width=""2.5"" points=""$(($pts | ForEach-Object { "$(F $_[0]),$(F $_[1])" }) -join ' ')""/>") }
        foreach ($p in $pts) { $null = $svg.Append("<circle cx=""$(F $p[0])"" cy=""$(F $p[1])"" r=""4"" fill=""$col""/><text class=""ax"" x=""$(F $p[0])"" y=""$(F $(if ($p[1] - 9 -lt $py + 6) { $p[1] + 17 } else { $p[1] - 9 }))"" text-anchor=""middle"">$(F $p[2])</text>") }
        $null = $svg.Append('</g>')
    }
    $i = 0; foreach ($b in $bins) { $cx = if ($bins.Count -gt 1) { $px + $slot * $i } else { $px + $pw / 2 }; $null = $svg.Append("<text class=""ax $c"" x=""$(F $cx)"" y=""$($py + $ph + 15)"" text-anchor=""middle"">$(TimeLabel $b)</text>"); $i++ }
    $lc = AppearAt ($t + 0.6); $lx = $px; $null = $svg.Append("<g class=""$lc"">")
    for ($s = 0; $s -lt $series.Count; $s++) { $null = $svg.Append("<rect x=""$lx"" y=""$($y + $h - 30)"" width=""10"" height=""10"" fill=""$(ColorFor $series[$s] $s)""/><text class=""lg"" x=""$($lx + 14)"" y=""$($y + $h - 21)"">$(Esc $series[$s])</text>"); $lx += 60 }
    $null = $svg.Append('</g>')
}

function Table($tileName, [double]$x, [double]$y, [double]$w, [double]$h, [string[]]$cols, [hashtable]$labels, [double]$t, [string]$emptyText = 'No results') {
    $rows = @($data.$tileName.rows); $tx = $x + 14; $ty = $y + 66
    $widths = @(); $total = 0; foreach ($cn in $cols) { $len = [math]::Max(("$($labels[$cn] ?? $cn)").Length, (@($rows | ForEach-Object { "$($_.$cn)".Length }) + 0 | Measure-Object -Maximum).Maximum); $widths += [math]::Min(40, $len); $total += [math]::Min(40, $len) }
    $scale = ($w - 28) / [math]::Max(1, $total)
    $c = AppearAt ($t + 0.2); $null = $svg.Append("<g class=""$c""><rect class=""th"" x=""$tx"" y=""$($ty - 15)"" width=""$($w - 28)"" height=""22""/>")
    $cx = $tx + 6; for ($k = 0; $k -lt $cols.Count; $k++) { $null = $svg.Append("<text class=""thx"" x=""$(F $cx)"" y=""$ty"">$(Esc ($labels[$cols[$k]] ?? $cols[$k]))</text>"); $cx += $widths[$k] * $scale }
    $null = $svg.Append('</g>')
    if (-not $rows.Count) { $ce = AppearAt ($t + 0.6); $null = $svg.Append("<g class=""$ce""><circle cx=""$($tx + 16)"" cy=""$($ty + 30)"" r=""9"" fill=""#107c10""/><path d=""M$($tx + 11),$($ty + 30) l4,4 l7,-8"" stroke=""#fff"" stroke-width=""2.2"" fill=""none""/><text class=""ok"" x=""$($tx + 32)"" y=""$($ty + 35)"">$(Esc $emptyText)</text></g>"); return }
    $maxRows = [math]::Floor(($h - 84) / 22)
    for ($r = 0; $r -lt [math]::Min($rows.Count, $maxRows); $r++) {
        $cr = AppearAt ($t + 0.5 + 0.15 * $r); $cy = $ty + 24 + 22 * $r; $cx = $tx + 6
        $null = $svg.Append("<g class=""$cr"">")
        for ($k = 0; $k -lt $cols.Count; $k++) {
            $val = $rows[$r].($cols[$k]); $txt = if ($val -is [double]) { F $val } else { "$val" }
            $maxChars = [math]::Floor($widths[$k] * $scale / 7.2); if ($txt.Length -gt $maxChars -and $maxChars -gt 3) { $txt = $txt.Substring(0, $maxChars - 1) + '…' }
            $cls = if ($cols[$k] -match 'Rejected|Errors|Denied' -and [double]"0$val" -gt 0) { 'tdw' } else { 'td' }
            $null = $svg.Append("<text class=""$cls"" x=""$(F $cx)"" y=""$cy"">$(Esc $txt)</text>"); $cx += $widths[$k] * $scale
        }
        $null = $svg.Append('</g>')
    }
    if ($rows.Count -gt $maxRows) { $null = $svg.Append("<text class=""ts $(AppearAt ($t + 1))"" x=""$tx"" y=""$($ty + 24 + 22 * $maxRows)"">+ $($rows.Count - $maxRows) more</text>") }
}

function Stop([double]$x, [double]$y, [double]$w, [double]$h, [string]$title, [string]$l1, [string]$l2) { $tour.Add(@{ x = $x; y = $y; w = $w; h = $h; title = $title; l1 = $l1; l2 = $l2 }) }

# ---- Layout -------------------------------------------------------------------------------------------------------
# Tour stops are added in reading order; the loop length depends on how many there are.
$script:T = 1   # placeholder until the stops are known; set below, then the drawing is redone
function Draw {
    $null = $svg.Clear(); $null = $css.Clear(); $tour.Clear(); $script:anim = 0
    $L = 150; $G = 12   # label column width, gap
    # Header (portal chrome)
    $null = $svg.Append("<rect width=""$W"" height=""$H"" fill=""#f3f2f1""/><rect width=""$W"" height=""40"" fill=""#0078d4""/>")
    $null = $svg.Append("<text x=""16"" y=""26"" class=""brand"">Microsoft Azure</text><text x=""170"" y=""26"" class=""crumb"">Dashboard  ›  AI Landing Zone - Monitoring</text>")
    $null = $svg.Append("<rect x=""$($W - 300)"" y=""8"" width=""284"" height=""24"" rx=""3"" fill=""#ffffff"" opacity="".95""/><text x=""$($W - 288)"" y=""25"" class=""pick"">UTC · Time range: Past 7 days</text>")
    $null = $svg.Append("<text x=""16"" y=""68"" class=""h1"">AI Landing Zone - Monitoring</text><text x=""330"" y=""68"" class=""ts"">Foundry (models and agents), AI Gateway and Azure Firewall, from the landing zone Log Analytics workspace · IDs are fictitious</text>")

    $rowsDef = @(
        @{ y = 84; h = 230; label = 'Foundry models'; note = 'One models account per environment; only the AI Gateway calls it' }
        @{ y = 326; h = 168; label = 'Foundry agents'; note = 'The agents account of each environment' }
        @{ y = 506; h = 230; label = 'AI Gateway'; note = 'Every model and tool call: who, which alias, outcome' }
        @{ y = 748; h = 168; label = 'Firewall'; note = 'Egress from the spokes and the AI Gateway subnet' }
    )
    $ti = 0.3
    foreach ($r in $rowsDef) { $c = AppearAt $ti; $null = $svg.Append("<g class=""$c""><rect class=""lab"" x=""16"" y=""$($r.y)"" width=""$($L - 10)"" height=""$($r.h)"" rx=""4""/><text class=""lh"" x=""28"" y=""$($r.y + 26)"">$(Esc $r.label)</text>"); $wy = $r.y + 48; foreach ($wd in (($r.note -split ' ') | ForEach-Object { $_ })) { } ; $line = ''; foreach ($wd in ($r.note -split ' ')) { if (("$line $wd").Length -gt 17) { $null = $svg.Append("<text class=""ln"" x=""28"" y=""$wy"">$(Esc $line.Trim())</text>"); $wy += 17; $line = $wd } else { $line = "$line $wd" } }; $null = $svg.Append("<text class=""ln"" x=""28"" y=""$wy"">$(Esc $line.Trim())</text></g>"); $ti += 0.3 }

    $X0 = 16 + $L; $avail = $W - $X0 - 16
    # Row 1: Foundry models
    $y = 84; $rh = 230; $w1 = [math]::Floor($avail * 0.31); $w2 = $w1; $w3 = $avail - $w1 - $w2 - 2 * $G
    Tile $X0 $y $w1 $rh 'Requests per environment' 'ModelRequests, per hour' 1.0; Columns 'Foundry models: requests per environment' $X0 $y $w1 $rh 'TimeGenerated' 'Requests' 'Env' 1.0
    Stop $X0 $y $w1 $rh 'Foundry models: requests per environment' 'Model requests that reached each environment''s Foundry, stacked by environment. Only the AI Gateway calls these accounts,' 'so this is the gateway''s traffic per environment. A gap or a sudden drop: check the gateway tiles below.'
    $x2 = $X0 + $w1 + $G; Tile $x2 $y $w2 $rh 'Latency' 'Average per request, milliseconds' 1.3; Lines 'Foundry models: latency' $x2 $y $w2 $rh 'TimeGenerated' 'LatencyMs' 'Env' 1.3
    Stop $x2 $y $w2 $rh 'Foundry models: latency' 'Average time Foundry takes to answer a request, per environment. Reasoning models such as gpt-5-mini take seconds.' 'Watch the trend: a rising line points to capacity limits; compare with throttling in the Foundry models workbook.'
    $x3 = $x2 + $w2 + $G; Tile $x3 $y $w3 $rh 'Usage and cost per environment' 'Tokens, errors, estimated cost (USD)' 1.6
    Table 'Foundry models: usage and cost per environment' $x3 $y $w3 $rh @('Env', 'Requests', 'InputTokens', 'OutputTokens', 'Errors', 'EstimatedCostUSD') @{ InputTokens = 'In tokens'; OutputTokens = 'Out tokens'; EstimatedCostUSD = 'Cost USD' } 1.6
    Stop $x3 $y $w3 $rh 'Foundry models: usage and cost' 'Requests, input and output tokens, errors and Foundry''s estimated cost per environment for the period.' 'Use it for chargeback and budgets. Errors here include the content-filter blocks and the throttling the smoke tests provoke.'
    # Row 2: Foundry agents
    $y = 326; $rh = 168; $wa = [math]::Floor($avail * 0.45)
    Tile $X0 $y $wa $rh 'Calls per environment' 'Agents account, per hour' 1.9; Columns 'Foundry agents: calls per environment' $X0 $y $wa $rh 'TimeGenerated' 'Calls' 'Env' 1.9
    Stop $X0 $y $wa $rh 'Foundry agents: calls per environment' 'Calls to each environment''s agents account: projects, agents, threads and runs.' 'Prompt agents themselves call models through the AI Gateway, so their model use appears in the gateway rows below.'
    $xb = $X0 + $wa + $G; $wb = $avail - $wa - $G; Tile $xb $y $wb $rh 'Calls, errors and latency' 'Per environment' 2.2
    Table 'Foundry agents: calls, errors and latency' $xb $y $wb $rh @('Env', 'Calls', 'Errors', 'AvgLatencyMs') @{ AvgLatencyMs = 'Avg latency ms' } 2.2
    Stop $xb $y $wb $rh 'Foundry agents: calls, errors and latency' 'Errors in red. In daily use they should stay near zero: when they rise, open Foundry portal > Tracing (from the' 'jumpbox) or the account''s logs in Log Analytics to see which operation failed and why.'
    # Row 3: AI Gateway
    $y = 506; $rh = 230; $wo = [math]::Floor($avail * 0.36); $wl = [math]::Floor($avail * 0.36); $wc = $avail - $wo - $wl - 2 * $G
    Tile $X0 $y $wo $rh 'Calls by outcome' 'Model and MCP tool calls, per hour (HTTP status)' 2.5; Columns 'AI Gateway: calls by outcome' $X0 $y $wo $rh 'TimeGenerated' 'Calls' 'Outcome' 2.5
    Stop $X0 $y $wo $rh 'AI Gateway: calls by outcome' 'Every model and tool call by HTTP status: 200 served, 400 content filter, 401 no token, 403 no role or budget used up,' '429 limit reached. Internet probes of the public endpoint (404s) are left out. A spike in 401/403/429: see the tables.'
    $xl = $X0 + $wo + $G; Tile $xl $y $wl $rh 'Calls per alias' 'Rejected = 401, 403 or 429; P95 = gateway latency' 2.8
    Table 'AI Gateway: calls per alias' $xl $y $wl $rh @('Alias', 'Calls', 'Succeeded', 'Rejected', 'P95Ms') @{ P95Ms = 'P95 ms' } 2.8
    Stop $xl $y $wl $rh 'AI Gateway: calls per alias' 'One row per alias (environment and purpose). The test aliases are rejected on purpose: token limit (429), cost limit (403).' 'On chat-<env>, rejections are callers without a token or without a role on that alias: dev can''t call chat-prod.'
    $xc = $xl + $wl + $G; $hc1 = 112; Tile $xc $y $wc $hc1 'Top callers' 'Entra object ID and app ID' 3.1
    Table 'AI Gateway: top callers' $xc $y $wc $hc1 @('Caller', 'Calls', 'Rejected') @{} 3.1
    Stop $xc $y $wc $hc1 'AI Gateway: top callers' 'Who calls the gateway, by Microsoft Entra object ID and app ID. Use it for chargeback, and to find a caller' 'that loops or hits limits. Here a single engineer ran every test, so there is one caller.'
    $hc2 = $rh - $hc1 - 6; $yc2 = $y + $hc1 + 6; Tile $xc $yc2 $wc $hc2 'MCP tool calls' 'Per tool server and outcome' 3.3
    Table 'AI Gateway: MCP tool calls' $xc $yc2 $wc $hc2 @('Server', 'Outcome', 'Calls') @{} 3.3
    Stop $xc $yc2 $wc $hc2 'AI Gateway: MCP tool calls' 'Tool calls through the gateway''s MCP tool servers (here Microsoft Learn). A blocked tool is refused inside a 200 response,' 'so check blocked tools in the AI Gateway workbook (tool calls with errors).'
    # Row 4: Firewall
    $y = 748; $rh = 168; $wf = [math]::Floor($avail * 0.36); $wg = [math]::Floor($avail * 0.30); $wt = $avail - $wf - $wg - 2 * $G
    Tile $X0 $y $wf $rh 'Allowed and denied' 'Application and network rules, per hour' 3.6; Columns 'Firewall: allowed and denied' $X0 $y $wf $rh 'TimeGenerated' 'Connections' 'Action' 3.6
    Stop $X0 $y $wf $rh 'Firewall: allowed and denied' 'All egress through the hub firewall, allowed (green) and denied (red). Steady allowed traffic is normal:' 'the spokes and the gateway reach Azure services through it. A new red block deserves a look at the tables on the right.'
    $xg = $X0 + $wf + $G; Tile $xg $y $wg $rh 'Denied from the AI Gateway subnet' 'Should be empty' 3.9
    Table 'Firewall: denied from the AI Gateway subnet' $xg $y $wg $rh @('SourceIp', 'Destination', 'DestinationPort', 'Denied') @{ DestinationPort = 'Port' } 3.9 'Nothing denied: the gateway has all it needs'
    Stop $xg $y $wg $rh 'Firewall: denied from the AI Gateway subnet' 'The most important firewall tile. Empty means the AI Gateway reaches everything it depends on (token counters,' 'identity, MCP servers). A row here breaks limits or tools: allow that destination in the firewall policy. An alert also fires.'
    $xt = $xg + $wg + $G; Tile $xt $y $wt $rh 'Top denied destinations' 'All sources' 4.2
    Table 'Firewall: top denied destinations' $xt $y $wt $rh @('SourceIp', 'Destination', 'DestinationPort', 'Denied') @{ DestinationPort = 'Port' } 4.2
    Stop $xt $y $wt $rh 'Firewall: top denied destinations' 'What the firewall refused, from any source. Here only the dev jumpbox (10.10.4.196) calling Windows telemetry' 'endpoints: harmless. Denials from snet-agent or snet-aigw would matter: they would block agents or the gateway.'

    # Tour: outline + caption per stop
    $cap = $H - 82
    $null = $svg.Append("<rect x=""16"" y=""$cap"" width=""$($W - 32)"" height=""70"" rx=""4"" class=""cap""/>")
    $t0 = $appearEnd
    $ci = During 0 $t0; $null = $svg.Append("<g class=""$ci""><text class=""ct"" x=""30"" y=""$($cap + 28)"">One page for the three sources: Foundry, AI Gateway, firewall</text><text class=""cb"" x=""30"" y=""$($cap + 52)"">The tiles load, then each one is explained. Data: a week of this landing zone's smoke tests (dev and prod).</text></g>")
    $k = 0
    foreach ($s in $tour) {
        $a = $t0 + $SecondsPerTile * $k; $b = $a + $SecondsPerTile; $c = During $a $b; $k++
        $null = $svg.Append("<rect class=""hl $c"" x=""$($s.x - 3)"" y=""$($s.y - 3)"" width=""$($s.w + 6)"" height=""$($s.h + 6)"" rx=""6""/>")
        $null = $svg.Append("<g class=""$c""><text class=""ct"" x=""30"" y=""$($cap + 24)"">$k / $($tour.Count) · $(Esc $s.title)</text><text class=""cb"" x=""30"" y=""$($cap + 44)"">$(Esc $s.l1)</text><text class=""cb"" x=""30"" y=""$($cap + 62)"">$(Esc $s.l2)</text></g>")
    }
    $end = $t0 + $SecondsPerTile * $tour.Count
    $ce = During $end ($end + 6); $null = $svg.Append("<g class=""$ce""><text class=""ct"" x=""30"" y=""$($cap + 28)"">Open it: Azure portal › Dashboard › Browse all dashboards › AI Landing Zone - Monitoring</text><text class=""cb"" x=""30"" y=""$($cap + 52)"">Drill down: Monitor › Workbooks › AI Landing Zone. Alerts email the team when a tile above needs action.</text></g>")
    return ($end + 6)
}
$script:T = 200; $total = Draw; $script:T = $total; $null = Draw

$style = @"
.tile{fill:#fff;stroke:#e1dfdd}.lab{fill:#fff;stroke:#e1dfdd}.tt{font:600 14px 'Segoe UI',sans-serif;fill:#323130}.ts{font:12px 'Segoe UI',sans-serif;fill:#605e5c}
.lh{font:600 15px 'Segoe UI',sans-serif;fill:#0078d4}.ln{font:12px 'Segoe UI',sans-serif;fill:#605e5c}.h1{font:600 20px 'Segoe UI',sans-serif;fill:#323130}
.brand{font:600 15px 'Segoe UI',sans-serif;fill:#fff}.crumb{font:13px 'Segoe UI',sans-serif;fill:#fff}.pick{font:12px 'Segoe UI',sans-serif;fill:#323130}
.axis{stroke:#c8c6c4;stroke-width:1}.grid{stroke:#edebe9;stroke-dasharray:3 3}.ax{font:10.5px 'Segoe UI',sans-serif;fill:#605e5c}
.lg{font:11.5px 'Segoe UI',sans-serif;fill:#323130}.lgv{font-weight:600}.empty{font:13px 'Segoe UI',sans-serif;fill:#8a8886}
.th{fill:#f3f2f1}.thx{font:600 11.5px 'Segoe UI',sans-serif;fill:#323130}.td{font:12px Consolas,'Segoe UI',monospace;fill:#323130}.tdw{font:600 12px Consolas,monospace;fill:#d13438}
.ok{font:600 12.5px 'Segoe UI',sans-serif;fill:#107c10}.hl{fill:none;stroke:#0078d4;stroke-width:4}
.cap{fill:#fff;stroke:#0078d4;stroke-width:1.5}.ct{font:700 16px 'Segoe UI',sans-serif;fill:#323130}.cb{font:13.5px 'Segoe UI',sans-serif;fill:#484644}
"@
$doc = "<svg xmlns=""http://www.w3.org/2000/svg"" viewBox=""0 0 $W $H"" width=""$W"" height=""$H"">`n<title>AI Landing Zone - Monitoring dashboard (simulation with real data)</title>`n<style>$style$($css.ToString())</style>`n$($svg.ToString())`n</svg>`n"
Set-Content -Path $out -Value $doc -NoNewline -Encoding utf8
Write-Host "Wrote $out ($([math]::Round((Get-Item $out).Length / 1KB)) KB, $($tour.Count) tiles, $([math]::Round($total)) s loop)"
