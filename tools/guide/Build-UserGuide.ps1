<#
.SYNOPSIS
Builds docs/USER-GUIDE.pdf from docs/USER-GUIDE.md: the same guide as a printable document, diagrams included.

The Markdown is converted to HTML with PowerShell 7's ConvertFrom-Markdown, the Mermaid diagrams are drawn by
mermaid.js in Microsoft Edge (headless), and Edge prints the page to PDF. Needs PowerShell 7, Microsoft Edge and
internet access (mermaid.js is loaded from a CDN while the page renders). Run it after every change to the guide, so
the Markdown and the PDF stay the same.

.EXAMPLE
./tools/guide/Build-UserGuide.ps1
./tools/guide/Build-UserGuide.ps1 -HtmlOnly   # keep docs/USER-GUIDE.preview.html to look at in a browser
#>
param([switch]$HtmlOnly)
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path "$PSScriptRoot/../..").Path
$md = Join-Path $root 'docs/USER-GUIDE.md'
$pdf = Join-Path $root 'docs/USER-GUIDE.pdf'
# The HTML sits next to the Markdown, so relative links to media/ resolve while Edge renders it.
$html = Join-Path $root 'docs/USER-GUIDE.preview.html'

$body = (ConvertFrom-Markdown -Path $md).Html
# Mermaid code blocks become <div class="mermaid"> for mermaid.js (the converter HTML-encodes them; decode back).
$body = [regex]::Replace($body, '<pre><code class="language-mermaid">(.*?)</code></pre>', {
        param($m) "<div class=""mermaid"">$([System.Net.WebUtility]::HtmlDecode($m.Groups[1].Value))</div>"
    }, 'Singleline')
# Links between chapters (#…) stay links inside the PDF. Links to other files of the repository become plain text:
# Edge would print them as absolute file:/// links to this computer's folders (its user name and path).
$body = [regex]::Replace($body, '<a href="(?!https?:|#)[^"]*">(.*?)</a>', '$1', 'Singleline')

$page = @"
<!doctype html>
<html lang="en"><head><meta charset="utf-8"><title>Azure AI Landing Zone: User guide</title>
<style>
  @page { size: A4; margin: 16mm 14mm 18mm 14mm; }
  body { font: 10.5pt/1.5 "Segoe UI", system-ui, sans-serif; color: #1b1f24; max-width: 180mm; margin: 0 auto; }
  h1 { font-size: 22pt; margin: 0 0 6pt; color: #0f3d73; }
  h2 { font-size: 16pt; margin: 22pt 0 6pt; color: #0f3d73; border-bottom: 1.5pt solid #c9d6e8; padding-bottom: 3pt; page-break-after: avoid; }
  h3 { font-size: 12.5pt; margin: 16pt 0 4pt; color: #1b3a5c; page-break-after: avoid; }
  h4 { font-size: 11pt; margin: 12pt 0 4pt; page-break-after: avoid; }
  h2.part { page-break-before: always; }
  p, li { orphans: 3; widows: 3; }
  table { border-collapse: collapse; width: 100%; margin: 6pt 0 10pt; font-size: 9.3pt; page-break-inside: auto; }
  tr { page-break-inside: avoid; }
  th { background: #eaf1fa; text-align: left; }
  th, td { border: 0.6pt solid #c9d1dc; padding: 3pt 5pt; vertical-align: top; }
  code { font: 9pt Consolas, "Cascadia Mono", monospace; background: #f3f5f8; padding: 0 2pt; border-radius: 2pt; }
  pre { background: #f3f5f8; border: 0.6pt solid #dde3ea; border-radius: 4pt; padding: 6pt 8pt; white-space: pre-wrap; word-break: break-all; page-break-inside: avoid; }
  pre code { background: none; padding: 0; font-size: 8.6pt; }
  blockquote { margin: 8pt 0; padding: 4pt 10pt; border-left: 3pt solid #0f6cbd; background: #f2f7fd; }
  .mermaid { text-align: center; margin: 8pt 0 12pt; page-break-inside: avoid; }
  img { max-width: 100%; }
  a { color: #0f5cad; text-decoration: none; }
</style>
<script src="https://cdn.jsdelivr.net/npm/mermaid@11/dist/mermaid.min.js"></script>
<script>mermaid.initialize({ startOnLoad: true, theme: 'neutral', securityLevel: 'loose', flowchart: { htmlLabels: true } });</script>
</head><body>
$body
<script>
  // Each "Part" heading starts a new page in the PDF.
  document.querySelectorAll('h2').forEach(h => { if (/^Part \d/.test(h.textContent)) h.classList.add('part'); });
</script>
</body></html>
"@
Set-Content -Path $html -Value $page -Encoding utf8
if ($HtmlOnly) { Write-Host "Wrote $html"; return }

$edge = @("${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe", "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $edge) { throw 'Microsoft Edge not found: it draws the diagrams and prints the PDF.' }
try {
    # virtual-time-budget lets mermaid.js finish drawing before Edge prints.
    & $edge --headless=new --disable-gpu --no-pdf-header-footer --virtual-time-budget=30000 --print-to-pdf="$pdf" "file:///$($html.Replace('\', '/'))" 2>$null | Out-Null
    Start-Sleep -Seconds 3
} finally { Remove-Item $html -ErrorAction SilentlyContinue }
if (-not (Test-Path $pdf)) { throw 'Edge did not write the PDF.' }
Write-Host "Wrote $pdf ($([math]::Round((Get-Item $pdf).Length / 1KB)) KB)"
