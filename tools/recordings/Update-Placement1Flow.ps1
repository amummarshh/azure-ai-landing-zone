<#
.SYNOPSIS
Rebuilds the animated part of docs/media/placement1-request-flow.svg (packets, highlights, captions) with CSS
keyframes only, which GitHub plays in every browser. The static diagram above the marker comment is kept as is.

Edit the hop table below (path, timing, highlight, caption) and re-run.
#>
$ErrorActionPreference = 'Stop'
$file = (Resolve-Path "$PSScriptRoot/../../docs/media/placement1-request-flow.svg").Path
$T = 76.0   # loop length in seconds
$fps = 12   # dot positions per second of movement
$capY = 732  # top of the caption panel

# Each hop: when it starts (s), how long the dot moves (s), the dot's path (points), its style, which box to outline,
# and the caption. A hop's dot and caption stay until the next hop starts.
$hops = @(
    @{ id = 'intro'; start = 0; title = 'A dev prompt agent asks the chat-dev alias a question'
        body = @('Watch the request travel the numbered flows of the diagram, then the answer come back.',
                 'Teal = request, blue = response, orange = the gateway''s side traffic (flow 3).')
        hl = @(36, 471, 268, 93) }
    @{ id = 's1'; start = 4; dur = 2.2; pts = @(170, 517, 150, 473, 250, 312, 280, 260); hl = @(176, 206, 208, 108)
        title = 'Step 1 of 9 · Agent Service → Azure Firewall (flow 1, chat-dev)'
        body = @('The agent in snet-agent (10.10.0.0/24) calls the gateway host name. The subnet''s route table sends 0.0.0.0/0',
                 'to the firewall 10.0.0.4, so the call crosses the spoke–hub peering to the firewall.') }
    @{ id = 's2'; start = 11; dur = 2.2; pts = @(280, 260, 280, 208, 448, 95, 470, 100); hl = @(446, 16, 308, 98)
        title = 'Step 2 of 9 · Firewall → AI Gateway endpoint (flow 1, Entra token)'
        body = @('Firewall rule *.ai.gateway.azure.com allows it. The firewall swaps the source to its own public IP, and the',
                 'call reaches the gateway''s public endpoint with the project''s Microsoft Entra token.') }
    @{ id = 's3'; start = 18; dur = 1; pts = @(470, 100, 470, 100); hl = @(446, 16, 308, 98); until = 31
        title = 'Step 3 of 9 · The gateway checks the call'
        body = @('Valid Entra token? The project''s identity holds AI Gateway Models User on chat-dev? Token, request and cost',
                 'limits OK? Any failure stops here (401, 403 or 429). This runs inside the Microsoft service.') }
    @{ id = 's3b'; start = 24; dur = 2.4; pts = @(515, 285, 410, 285, 382, 285, 280, 260, 200, 215); hl = @(176, 206, 208, 108); kind = 'side'
        title = 'Side traffic · AI Gateway outbound → Azure Firewall (flow 3, egress)'
        body = @('To count tokens, the gateway reaches its counter store on TCP 6380 (rule aigw-managed-redis), plus identity',
                 'endpoints and MCP servers, from snet-aigw through the firewall. Without that rule, token limits don''t work.') }
    @{ id = 's4'; start = 31; dur = 1.8; pts = @(470, 100, 560, 110, 515, 208, 515, 260); hl = @(406, 206, 218, 108)
        title = 'Step 4 of 9 · Same gateway, outbound side in the hub'
        body = @('The alias chat-dev picks the dev Foundry backend. The gateway sends that call from its own delegated subnet',
                 'snet-aigw (10.0.1.0/24) inside the hub VNet, with the gateway''s managed identity.') }
    @{ id = 's5'; start = 38; dur = 2.4; pts = @(515, 260, 500, 312, 455, 473, 445, 517); hl = @(316, 471, 258, 93)
        title = 'Step 5 of 9 · AI Gateway outbound → PE Foundry models dev (flow 2, private routing)'
        body = @('The peered dev range 10.10.0.0/21 is more specific than 0.0.0.0/0, so the call goes straight over the hub–dev',
                 'peering to the private endpoint in snet-pe (10.10.2.0/24), not through the firewall.') }
    @{ id = 's6'; start = 45; dur = 1.4; pts = @(445, 517, 445, 517); hl = @(316, 471, 258, 93)
        title = 'Step 6 of 9 · Private Link to Foundry models (dev)'
        body = @('Behind the private endpoint, the models account has public access and keys disabled: only the gateway''s identity',
                 'can call it. The content filter checks the prompt, and gpt-5-mini answers.') }
    @{ id = 's7'; start = 51; dur = 3; pts = @(445, 517, 455, 473, 500, 312, 515, 208, 560, 110, 470, 100); hl = @(446, 16, 308, 98); kind = 'ret'
        title = 'Step 7 of 9 · The answer returns to the gateway'
        body = @('Same connections backwards: private endpoint → peering → snet-aigw → gateway. The gateway records caller,',
                 'alias, tokens and status, and sends the trace to Application Insights.') }
    @{ id = 's8'; start = 59; dur = 2.2; pts = @(470, 100, 448, 95, 280, 208, 280, 260); hl = @(176, 206, 208, 108); kind = 'ret'
        title = 'Step 8 of 9 · Gateway endpoint → Azure Firewall'
        body = @('The gateway answers the address it saw in step 2: the firewall''s public IP. The response comes back into the',
                 'landing zone at the hub firewall.') }
    @{ id = 's9'; start = 66; dur = 2.2; pts = @(280, 260, 250, 312, 150, 473, 170, 517); hl = @(36, 471, 268, 93); kind = 'ret'
        title = 'Step 9 of 9 · Azure Firewall → Agent Service: done'
        body = @('The firewall matches the response to the open connection and returns it over the peering to the agent. The round',
                 'trip takes about a second. Prod follows the same flows with chat-prod and its own PE Foundry models prod.') }
)

function P([double]$seconds) { [math]::Round([math]::Min(100.0, [math]::Max(0.0, $seconds / $T * 100.0)), 3) }
function Esc([string]$s) { $s.Replace('&', '&amp;').Replace('<', '&lt;').Replace('>', '&gt;') }
$css = [System.Text.StringBuilder]::new(); $svg = [System.Text.StringBuilder]::new()

for ($i = 0; $i -lt $hops.Count; $i++) {
    $h = $hops[$i]
    $next = if ($i + 1 -lt $hops.Count) { $hops[$i + 1].start } else { $T }
    $vis0 = $h.start; $vis1 = $next
    # Visibility of caption and highlight: until the next hop starts. The dot may stay longer (until).
    $first = $(if ($i -eq 0) { 1 } else { 0 })
    $null = $css.Append("@keyframes v_$($h.id){0%{opacity:$first}$(P ($vis0))%{opacity:$first}$(P ($vis0 + 0.01))%{opacity:1}$(P $vis1)%{opacity:1}$(P ($vis1 + 0.01))%{opacity:0}100%{opacity:0}}")
    $null = $css.Append(".v_$($h.id){opacity:$first;animation:v_$($h.id) ${T}s linear infinite}")
    $dot1 = if ($h.until) { $h.until } else { $next }
    $null = $css.Append("@keyframes d_$($h.id){0%{opacity:0}$(P ($vis0))%{opacity:0}$(P ($vis0 + 0.01))%{opacity:1}$(P $dot1)%{opacity:1}$(P ($dot1 + 0.01))%{opacity:0}100%{opacity:0}}")
    $null = $css.Append(".d_$($h.id){opacity:0;animation:d_$($h.id) ${T}s linear infinite}")

    # Highlight
    $c = $(if ($h.kind -eq 'side') { ' style="stroke:var(--side)"' } else { '' })
    $null = $svg.Append("<rect class=""hl v_$($h.id)"" x=""$($h.hl[0])"" y=""$($h.hl[1])"" width=""$($h.hl[2])"" height=""$($h.hl[3])"" rx=""12""$c/>`n")

    # Dot moving along the polyline. Image renderers (GitHub shows SVGs as images) don't play movement reliably, so
    # the dot is drawn at $fps positions per second along the path and each position is lit in turn (opacity only).
    if ($h.pts) {
        $p = $h.pts; $n = $p.Count / 2; $len = @(0.0)
        for ($k = 1; $k -lt $n; $k++) { $len += $len[-1] + [math]::Sqrt([math]::Pow($p[2 * $k] - $p[2 * $k - 2], 2) + [math]::Pow($p[2 * $k + 1] - $p[2 * $k - 1], 2)) }
        $steps = [math]::Max(2, [int][math]::Ceiling($h.dur * $fps))
        $kind = $(if ($h.kind) { " $($h.kind)" } else { '' })
        $dotEnd = if ($h.until) { $h.until } else { $next }
        for ($j = 0; $j -le $steps; $j++) {
            $d = $len[-1] * $j / $steps; $k = 1
            while ($k -lt $n - 1 -and $len[$k] -lt $d) { $k++ }
            $seg = [math]::Max(1e-9, $len[$k] - $len[$k - 1]); $f = [math]::Min(1, [math]::Max(0, ($d - $len[$k - 1]) / $seg))
            $x = [math]::Round($p[2 * $k - 2] + ($p[2 * $k] - $p[2 * $k - 2]) * $f, 1); $y = [math]::Round($p[2 * $k - 1] + ($p[2 * $k + 1] - $p[2 * $k - 1]) * $f, 1)
            $t0 = $h.start + $h.dur * $j / $steps
            $t1 = if ($j -eq $steps) { $dotEnd } else { $h.start + $h.dur * ($j + 1) / $steps }
            $name = "q_$($h.id)_$j"
            $null = $css.Append("@keyframes $name{0%,$(P $t0)%{opacity:0}$(P ($t0 + 0.005))%,$(P $t1)%{opacity:1}$(P ($t1 + 0.005))%,100%{opacity:0}}.$name{opacity:0;animation:$name ${T}s linear infinite}")
            $null = $svg.Append("<circle class=""pk$kind $name"" r=""10"" cx=""$x"" cy=""$y""/>")
        }
        $null = $svg.Append("`n")
    }
}

# Caption panel
$null = $svg.Append("<rect class=""cap"" x=""20"" y=""$capY"" width=""1160"" height=""96"" rx=""12""/>`n")
foreach ($h in $hops) {
    $null = $svg.Append("<g class=""v_$($h.id)""><text class=""ct"" x=""40"" y=""$($capY + 34)"">$(Esc $h.title)</text>")
    $y = $(if ($h.body.Count -eq 1) { $capY + 64 } else { $capY + 60 })
    foreach ($line in $h.body) { $null = $svg.Append("<text class=""cb"" x=""40"" y=""$y"">$(Esc $line)</text>"); $y += 22 }
    $null = $svg.Append("</g>`n")
}

$text = Get-Content $file -Raw
$marker = '<!-- ===== Animated highlights ===== -->'
$i = $text.IndexOf($marker); if ($i -lt 0) { throw 'Marker comment not found.' }
$text = $text.Substring(0, $i) + $marker + "`n" + $svg.ToString() + '</svg>' + "`n"
$text = [regex]::Replace($text, '(?s)/\* animation:start \*/.*?/\* animation:end \*/', '')
$text = $text.Replace('</style>', "/* animation:start */$($css.ToString())/* animation:end */`n</style>")
Set-Content -Path $file -Value $text -NoNewline -Encoding utf8
Write-Host "Updated $file ($([math]::Round((Get-Item $file).Length / 1KB)) KB, ${T}s loop)"
