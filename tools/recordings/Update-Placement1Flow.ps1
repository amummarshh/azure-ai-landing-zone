<#
.SYNOPSIS
Rebuilds the animated part of docs/media/placement1-request-flow.svg (packets, highlights, captions) with CSS
keyframes only, which GitHub plays in every browser. The static diagram above the marker comment is kept as is.

Edit the hop table below (path, timing, highlight, caption) and re-run.
#>
$ErrorActionPreference = 'Stop'
$file = (Resolve-Path "$PSScriptRoot/../../docs/media/placement1-request-flow.svg").Path
$T = 76.0   # loop length in seconds

# Each hop: when it starts (s), how long the dot moves (s), the dot's path (points), its style, which box to outline,
# and the caption. A hop's dot and caption stay until the next hop starts.
$hops = @(
    @{ id = 'intro'; start = 0; title = 'A dev prompt agent asks the chat-dev alias a question'
        body = @('Watch the request travel hop by hop, then the answer come back. Teal = request, blue = response, orange = side traffic.')
        hl = @(46, 466, 198, 118) }
    @{ id = 's1'; start = 4; dur = 2.2; pts = @(145, 525, 145, 400, 300, 302, 300, 247); hl = @(196, 188, 208, 118)
        title = '1 · Agent → hub firewall'
        body = @('The agent in snet-agent (10.10.0.0/24) calls the gateway host name. The subnet''s route table sends 0.0.0.0/0',
                 'to the firewall 10.0.0.4, so the call crosses the spoke–hub peering to the firewall.') }
    @{ id = 's2'; start = 11; dur = 2.2; pts = @(300, 247, 300, 192, 700, 80, 760, 74); hl = @(696, 30, 338, 88)
        title = '2 · Firewall → AI Gateway endpoint'
        body = @('Firewall rule *.ai.gateway.azure.com allows it. The firewall swaps the source to its own public IP, and the',
                 'call leaves the landing zone for the gateway''s public endpoint over the Microsoft backbone.') }
    @{ id = 's3'; start = 18; dur = 1; pts = @(760, 74, 865, 74); hl = @(696, 30, 338, 88); until = 31
        title = '3 · The gateway checks the call'
        body = @('Valid Microsoft Entra token? The project''s identity holds AI Gateway Models User on chat-dev? Token, request',
                 'and cost limits OK? Any failure stops here (401, 403 or 429). This runs inside the Microsoft service.') }
    @{ id = 's3b'; start = 24; dur = 2.4; pts = @(915, 302, 915, 316, 300, 316, 300, 247, 200, 230, 125, 104); hl = @(16, 24, 218, 84); kind = 'side'
        title = '3b · Side traffic: the gateway''s own calls go through the firewall'
        body = @('To count tokens, the gateway reaches its counter store on TCP 6380 (rule aigw-managed-redis), plus identity',
                 'endpoints and MCP servers: from snet-aigw, following 0.0.0.0/0 → firewall. Without that rule, token limits don''t work.') }
    @{ id = 's4'; start = 31; dur = 1.8; pts = @(865, 74, 915, 114, 915, 247); hl = @(796, 188, 238, 118)
        title = '4 · Gateway outbound, in the hub'
        body = @('The alias chat-dev picks the dev Foundry backend. The gateway sends that call from its own delegated subnet',
                 'snet-aigw (10.0.1.0/24) inside the hub VNet, with the gateway''s managed identity.') }
    @{ id = 's5'; start = 38; dur = 2.4; pts = @(915, 247, 915, 360, 340, 440, 340, 525); hl = @(256, 466, 168, 118)
        title = '5 · Over the peering, not through the firewall'
        body = @('The peered dev range 10.10.0.0/21 is more specific than 0.0.0.0/0, so the call goes straight over the hub–dev',
                 'peering to the models account''s private endpoint in snet-pe (10.10.2.x). Private DNS resolves its name.') }
    @{ id = 's6'; start = 45; dur = 1.4; pts = @(340, 525, 515, 525); hl = @(436, 466, 158, 118)
        title = '6 · Private Link to Foundry models (dev)'
        body = @('The models account has public access and keys disabled: only the gateway''s identity can call it. The content',
                 'filter checks the prompt, and gpt-5-mini answers.') }
    @{ id = 's7'; start = 51; dur = 3; pts = @(515, 525, 340, 525, 340, 440, 915, 360, 915, 114, 865, 74); hl = @(696, 30, 338, 88); kind = 'ret'
        title = '7 · The answer returns to the gateway'
        body = @('Same connections backwards: private endpoint → peering → snet-aigw → gateway. The gateway records caller, alias,',
                 'tokens and status, and sends the trace to Application Insights.') }
    @{ id = 's8'; start = 59; dur = 2.2; pts = @(865, 74, 700, 80, 300, 192, 300, 247); hl = @(196, 188, 208, 118); kind = 'ret'
        title = '8 · Gateway → firewall''s public IP'
        body = @('The gateway answers the address it saw in step 2: the firewall''s public IP. The response comes back into the',
                 'landing zone at the hub firewall.') }
    @{ id = 's9'; start = 66; dur = 2.2; pts = @(300, 247, 300, 302, 145, 400, 145, 525); hl = @(46, 466, 198, 118); kind = 'ret'
        title = '9 · Firewall → agent: done'
        body = @('The firewall matches the response to the open connection and returns it over the peering to the agent.',
                 'The whole round trip takes about a second. Prod follows the same path with chat-prod and its own Foundry.') }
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

    # Dot moving along the polyline: one keyframe per vertex, spaced by segment length
    if ($h.pts) {
        $p = $h.pts; $n = $p.Count / 2; $len = @(0.0)
        for ($k = 1; $k -lt $n; $k++) { $len += $len[-1] + [math]::Sqrt([math]::Pow($p[2 * $k] - $p[2 * $k - 2], 2) + [math]::Pow($p[2 * $k + 1] - $p[2 * $k - 1], 2)) }
        $frames = "0%{transform:translate($($p[0])px,$($p[1])px)}"
        for ($k = 0; $k -lt $n; $k++) {
            $at = $h.start + $h.dur * ($len[$k] / $len[-1])
            $frames += "$(P $at)%{transform:translate($($p[2 * $k])px,$($p[2 * $k + 1])px)}"
        }
        $frames += "100%{transform:translate($($p[-2])px,$($p[-1])px)}"
        $null = $css.Append("@keyframes m_$($h.id){$frames}.m_$($h.id){animation:m_$($h.id) ${T}s linear infinite}")
        $kind = $(if ($h.kind) { " $($h.kind)" } else { '' })
        $null = $svg.Append("<g class=""d_$($h.id)""><circle class=""pk$kind m_$($h.id)"" r=""10"" cx=""0"" cy=""0"" style=""transform:translate($($p[0])px,$($p[1])px)""/></g>`n")
    }
}

# Caption panel
$null = $svg.Append("<rect class=""cap"" x=""20"" y=""662"" width=""1160"" height=""96"" rx=""12""/>`n")
foreach ($h in $hops) {
    $null = $svg.Append("<g class=""v_$($h.id)""><text class=""ct"" x=""40"" y=""696"">$(Esc $h.title)</text>")
    $y = $(if ($h.body.Count -eq 1) { 726 } else { 722 })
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
