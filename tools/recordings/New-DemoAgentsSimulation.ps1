<#
.SYNOPSIS
Draws docs/media/demo-6-agents.svg: demo step 6 (agents through the gateway), done in the Foundry portal on the
jumpbox. A drawn walkthrough of the portal steps, not a screenshot; the connection details shown are the real ones of
this landing zone's dev project (name, type, authentication, target, model), with the host name replaced.
Opacity-only CSS animation, so GitHub plays it as an image.
#>
param([double]$SecondsPerStep = 8)
$ErrorActionPreference = 'Stop'
$out = (Resolve-Path "$PSScriptRoot/../../docs/media").Path + '/demo-6-agents.svg'
$inv = [Globalization.CultureInfo]::InvariantCulture
function F([double]$n) { $n.ToString('0.###', $inv) }
function Esc([string]$s) { "$s".Replace('&', '&amp;').Replace('<', '&lt;').Replace('>', '&gt;') }

$steps = @(
    @{ t = 'On the jumpbox (Bastion), open the Foundry portal'; a = 'https://ai.azure.com, sign in, open project agents of the dev agents account.'; b = 'The portal website is public; the project''s resources are private, which is why this runs on the jumpbox.' }
    @{ t = 'New agent, then pick its model: Connections'; a = 'Agents > New agent > Build an agent > Model > Connections.'; b = 'The only models offered come from the AI Gateway connection: the agents account has no model deployments of its own.' }
    @{ t = 'Choose AI Gateway · aigw-ailz-eus2-model-gateway, model chat-dev'; a = 'The agent''s model is aigw-ailz-eus2-model-gateway/chat-dev. Save.'; b = 'Change the model behind chat-dev later on the gateway: no agent needs to be edited.' }
    @{ t = 'Ask a question: the answer comes through the gateway'; a = 'Ask: "In one sentence, why should an agent''s model calls go through a gateway?"'; b = 'Agent Service > hub firewall > AI Gateway (token check, limits, routing) > private endpoint > Foundry models.' }
    @{ t = 'The connection behind it'; a = 'Build > Models > Deployments > Connections: type API Management, authentication Project Managed Identity.'; b = 'The project''s identity holds AI Gateway Models User on chat-dev, so every agent in the project can use it with no extra access.' }
)
$W = 1280; $H = 720; $T = $SecondsPerStep * $steps.Count + 2
$css = [System.Text.StringBuilder]::new(); $svg = [System.Text.StringBuilder]::new(); $script:n = 0
function During([double]$t0, [double]$t1) {
    $script:n++; $c = "s$($script:n)"
    $null = $css.Append("@keyframes $c{0%,$(F ($t0 / $T * 100))%{opacity:0}$(F (($t0 + 0.3) / $T * 100))%,$(F ($t1 / $T * 100))%{opacity:1}$(F (($t1 + 0.3) / $T * 100))%,100%{opacity:0}}.$c{opacity:0;animation:$c $(F $T)s linear infinite}")
    return $c
}
function St([int]$k) { $SecondsPerStep * $k }

$null = $svg.Append("<rect width=""$W"" height=""$H"" class=""bg""/>")
$null = $svg.Append("<text class=""h1"" x=""28"" y=""38"">Demo step 6 · Agents through the gateway (Foundry portal, on the jumpbox)</text><text class=""sub"" x=""28"" y=""60"">A drawn walkthrough of the portal steps, not a screenshot. The connection details are this landing zone's real ones.</text>")
# Browser frame
$null = $svg.Append("<rect class=""win"" x=""28"" y=""76"" width=""820"" height=""500"" rx=""8""/><rect class=""bar"" x=""28"" y=""76"" width=""820"" height=""34"" rx=""8""/><rect class=""bar"" x=""28"" y=""96"" width=""820"" height=""14""/>")
$null = $svg.Append("<circle cx=""48"" cy=""93"" r=""5"" fill=""#ff5f57""/><circle cx=""64"" cy=""93"" r=""5"" fill=""#febc2e""/><circle cx=""80"" cy=""93"" r=""5"" fill=""#28c840""/><rect class=""url"" x=""100"" y=""83"" width=""620"" height=""20"" rx=""10""/><text class=""urlt"" x=""114"" y=""97"">ai.azure.com · Foundry · project agents  (jumpbox vmailzdeveus2jb, through Bastion)</text>")
$null = $svg.Append("<rect class=""nav"" x=""28"" y=""110"" width=""170"" height=""466""/><text class=""navh"" x=""44"" y=""140"">agents</text>")
$i = 0; foreach ($navItem in 'Overview', 'Agents', 'Playgrounds', 'Models', 'Tracing', 'Connections') { $null = $svg.Append("<text class=""navi"" x=""44"" y=""$(176 + 30 * $i)"">$navItem</text>"); $i++ }

# Step 0: project overview
$c = During (St 0) (St 1)
$null = $svg.Append("<g class=""$c""><rect class=""sel"" x=""32"" y=""194"" width=""162"" height=""26"" rx=""4""/><text class=""navs"" x=""44"" y=""212"">Agents</text><text class=""ph"" x=""226"" y=""150"">Agents</text><text class=""pt"" x=""226"" y=""180"">No agents yet in project agents</text><rect class=""btn"" x=""226"" y=""200"" width=""130"" height=""34"" rx=""5""/><text class=""btnt"" x=""244"" y=""222"">+ New agent</text></g>")
# Step 1: model picker
$c = During (St 1) (St 2)
$null = $svg.Append("<g class=""$c""><text class=""ph"" x=""226"" y=""150"">Build an agent › Model</text><rect class=""tab"" x=""226"" y=""170"" width=""110"" height=""30"" rx=""4""/><text class=""tabt"" x=""240"" y=""190"">Deployments</text><rect class=""tabon"" x=""342"" y=""170"" width=""120"" height=""30"" rx=""4""/><text class=""tabton"" x=""356"" y=""190"">Connections</text>")
$null = $svg.Append("<text class=""pt"" x=""226"" y=""236"">Deployments: none in this account</text><rect class=""card"" x=""226"" y=""256"" width=""590"" height=""64"" rx=""6""/><text class=""ct"" x=""244"" y=""282"">AI Gateway · aigw-ailz-eus2-model-gateway</text><text class=""cs"" x=""244"" y=""304"">models: chat-dev</text></g>")
# Step 2: chosen
$c = During (St 2) (St 3)
$null = $svg.Append("<g class=""$c""><text class=""ph"" x=""226"" y=""150"">Agent settings</text><text class=""lbl"" x=""226"" y=""186"">Model</text><rect class=""field"" x=""226"" y=""196"" width=""590"" height=""36"" rx=""5""/><text class=""fv"" x=""240"" y=""220"">aigw-ailz-eus2-model-gateway/chat-dev</text>")
$null = $svg.Append("<text class=""lbl"" x=""226"" y=""262"">Instructions</text><rect class=""field"" x=""226"" y=""272"" width=""590"" height=""60"" rx=""5""/><text class=""fp"" x=""240"" y=""296"">You answer questions about the landing zone.</text><rect class=""btn"" x=""226"" y=""348"" width=""90"" height=""34"" rx=""5""/><text class=""btnt"" x=""252"" y=""370"">Save</text></g>")
# Step 3: chat + path
$c = During (St 3) (St 4)
$null = $svg.Append("<g class=""$c""><text class=""ph"" x=""226"" y=""150"">Playground</text><rect class=""me"" x=""300"" y=""172"" width=""516"" height=""52"" rx=""10""/><text class=""met"" x=""316"" y=""194"">In one sentence, why should an agent's model calls</text><text class=""met"" x=""316"" y=""214"">go through a gateway?</text>")
$null = $svg.Append("<rect class=""ai"" x=""226"" y=""240"" width=""516"" height=""52"" rx=""10""/><text class=""ait"" x=""242"" y=""262"">The model's answer appears here, served by</text><text class=""ait"" x=""242"" y=""282"">gpt-5-mini through the AI Gateway alias chat-dev.</text>")
$px = 226; $py = 330; $boxes = @('Agent Service', 'Hub firewall', 'AI Gateway', 'Private endpoint', 'Foundry models')
for ($k = 0; $k -lt $boxes.Count; $k++) { $bx = $px + $k * 120; $null = $svg.Append("<rect class=""pb"" x=""$bx"" y=""$py"" width=""106"" height=""44"" rx=""6""/><text class=""pbt"" x=""$($bx + 53)"" y=""$($py + 27)"" text-anchor=""middle"">$(Esc $boxes[$k])</text>"); if ($k -lt $boxes.Count - 1) { $null = $svg.Append("<path class=""pa"" d=""M$($bx + 107),$($py + 22) l11,0 m-4,-4 l4,4 l-4,4""/>") } }
$null = $svg.Append("<text class=""cs"" x=""226"" y=""400"">token check · role on chat-dev · token and cost limits · failover · telemetry</text></g>")
# Step 4: connection details (real)
$c = During (St 4) ($T - 0.5)
$null = $svg.Append("<g class=""$c""><rect class=""sel"" x=""32"" y=""314"" width=""162"" height=""26"" rx=""4""/><text class=""navs"" x=""44"" y=""332"">Connections</text><text class=""ph"" x=""226"" y=""150"">Connection details</text>")
$rows = @(@('Name', 'aigw-ailz-eus2-model-gateway'), @('Type', 'API Management  (kind: AiGateway)'), @('Authentication', 'Project Managed Identity'), @('Target', 'https://aigw-ailz-k3p9x2a7bq4mz.eastus2-01.ai.gateway.azure.com/'), @('', '   default/models/openai/v1'), @('Models', 'chat-dev'))
$ry = 186; foreach ($r in $rows) { $null = $svg.Append("<text class=""lbl"" x=""226"" y=""$ry"">$(Esc $r[0])</text><text class=""fv"" x=""380"" y=""$ry"">$(Esc $r[1])</text>"); $ry += 34 }
$null = $svg.Append("</g>")

# Right panel: what this proves
$null = $svg.Append("<rect class=""side"" x=""868"" y=""76"" width=""384"" height=""500"" rx=""8""/><text class=""sh"" x=""888"" y=""106"">What this shows</text>")
$pts = @('App teams build agents in their own project.', 'They can only pick gateway models: the agents account has none.', 'Limits, budgets, failover and telemetry apply to agents too.', 'The project''s managed identity calls the gateway: no keys.', 'The platform team can change the model behind chat-dev without touching any agent.')
$py2 = 140; foreach ($p in $pts) { $null = $svg.Append("<circle cx=""894"" cy=""$($py2 - 5)"" r=""4"" fill=""#0b8f80""/>"); $words = $p -split ' '; $line = ''; foreach ($word in $words) { if (("$line $word").Length -gt 40) { $null = $svg.Append("<text class=""sp"" x=""906"" y=""$py2"">$(Esc $line.Trim())</text>"); $py2 += 20; $line = $word } else { $line = "$line $word" } }; $null = $svg.Append("<text class=""sp"" x=""906"" y=""$py2"">$(Esc $line.Trim())</text>"); $py2 += 34 }

# Caption
$cap = 592
$null = $svg.Append("<rect class=""cap"" x=""28"" y=""$cap"" width=""1224"" height=""104"" rx=""8""/>")
for ($k = 0; $k -lt $steps.Count; $k++) {
    $c = During (St $k) $(if ($k -eq $steps.Count - 1) { $T - 0.5 } else { St ($k + 1) })
    $null = $svg.Append("<g class=""$c""><text class=""capt"" x=""46"" y=""$($cap + 30)"">$($k + 1) / $($steps.Count) · $(Esc $steps[$k].t)</text><text class=""capb"" x=""46"" y=""$($cap + 58)"">$(Esc $steps[$k].a)</text><text class=""capb"" x=""46"" y=""$($cap + 82)"">$(Esc $steps[$k].b)</text></g>")
}
$style = @"
.bg{fill:#f7f8fb}.h1{font:700 21px 'Segoe UI',sans-serif;fill:#17202e}.sub{font:13px 'Segoe UI',sans-serif;fill:#6b778c}
.win{fill:#fff;stroke:#c9d1de}.bar{fill:#eef1f6}.url{fill:#fff;stroke:#c9d1de}.urlt{font:12px 'Segoe UI',sans-serif;fill:#46536a}
.nav{fill:#f3f4f8}.navh{font:700 15px 'Segoe UI',sans-serif;fill:#17202e}.navi{font:14px 'Segoe UI',sans-serif;fill:#46536a}.navs{font:600 14px 'Segoe UI',sans-serif;fill:#fff}.sel{fill:#5b5fc7}
.ph{font:700 19px 'Segoe UI',sans-serif;fill:#17202e}.pt{font:14px 'Segoe UI',sans-serif;fill:#6b778c}
.btn{fill:#5b5fc7}.btnt{font:600 14px 'Segoe UI',sans-serif;fill:#fff}.tab{fill:#f3f4f8;stroke:#c9d1de}.tabt{font:13px 'Segoe UI',sans-serif;fill:#46536a}.tabon{fill:#e8e9fb;stroke:#5b5fc7}.tabton{font:600 13px 'Segoe UI',sans-serif;fill:#3d3fa0}
.card{fill:#fff;stroke:#5b5fc7;stroke-width:2}.ct{font:600 15px 'Segoe UI',sans-serif;fill:#17202e}.cs{font:13px 'Segoe UI',sans-serif;fill:#46536a}
.lbl{font:600 13px 'Segoe UI',sans-serif;fill:#46536a}.field{fill:#fff;stroke:#c9d1de}.fv{font:14px Consolas,monospace;fill:#17202e}.fp{font:13px 'Segoe UI',sans-serif;fill:#6b778c}
.me{fill:#5b5fc7}.met{font:14px 'Segoe UI',sans-serif;fill:#fff}.ai{fill:#f3f4f8;stroke:#c9d1de}.ait{font:italic 14px 'Segoe UI',sans-serif;fill:#46536a}
.pb{fill:#ddf3f0;stroke:#0b8f80}.pbt{font:600 12px 'Segoe UI',sans-serif;fill:#0b6f64}.pa{stroke:#0b8f80;stroke-width:2;fill:none}
.side{fill:#fff;stroke:#0b8f80;stroke-width:1.5}.sh{font:700 16px 'Segoe UI',sans-serif;fill:#17202e}.sp{font:14px 'Segoe UI',sans-serif;fill:#46536a}
.cap{fill:#fff;stroke:#5b5fc7;stroke-width:1.5}.capt{font:700 17px 'Segoe UI',sans-serif;fill:#17202e}.capb{font:14px 'Segoe UI',sans-serif;fill:#46536a}
"@
$doc = "<svg xmlns=""http://www.w3.org/2000/svg"" viewBox=""0 0 $W $H"" width=""$W"" height=""$H"">`n<title>Demo step 6: agents through the gateway</title>`n<style>$style$($css.ToString())</style>`n$($svg.ToString())`n</svg>`n"
Set-Content -Path $out -Value $doc -NoNewline -Encoding utf8
Write-Host "Wrote $out ($([math]::Round((Get-Item $out).Length / 1KB)) KB, $(F $T) s loop)"
