<#
.SYNOPSIS
Builds docs/media/ai-landing-zone-slides-preview.svg: every slide of docs/slides/ai-landing-zone-explained.html as an
auto-playing animation that GitHub can show (it plays like an image, without controls).

Each slide is captured in its finished state with headless Microsoft Edge (reduced motion shows every element at
once), then shown for -SecondsPerSlide in a loop, with "n / total" in the corner.

.EXAMPLE
./tools/recordings/New-SlidesPreview.ps1
./tools/recordings/New-SlidesPreview.ps1 -SecondsPerSlide 10
#>
param(
    [int]$SecondsPerSlide = 15,
    [int]$JpegQuality = 78
)
$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path "$PSScriptRoot/../..").Path
$deck = Join-Path $repo 'docs/slides/ai-landing-zone-explained.html'
$output = Join-Path $repo 'docs/media/ai-landing-zone-slides-preview.svg'
$work = Join-Path ([IO.Path]::GetTempPath()) "ailz-slides-$(Get-Random)"
New-Item -ItemType Directory -Path $work | Out-Null

$edge = @("${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe", "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $edge) { throw 'Microsoft Edge not found.' }
$count = ([regex]::Matches((Get-Content $deck -Raw), '<section class="slide"')).Count
$uri = ([uri]$deck).AbsoluteUri

foreach ($n in 1..$count) {
    $png = Join-Path $work ('{0:d2}.png' -f $n)
    $p = Start-Process $edge -PassThru -WindowStyle Hidden -ArgumentList @('--headless=new', '--disable-gpu', '--hide-scrollbars',
        '--force-prefers-reduced-motion', '--window-size=1400,900', '--virtual-time-budget=2500', "--user-data-dir=$work\profile",
        "--screenshot=$png", "$uri#slide-$n")
    if (-not $p.WaitForExit(30000)) { $p.Kill() }
    if (-not (Test-Path $png)) { throw "Slide $n was not captured." }
    Write-Host "Captured slide $n / $count"
}

Add-Type -AssemblyName System.Drawing
$codec = [System.Drawing.Imaging.ImageCodecInfo]::GetImageEncoders() | Where-Object MimeType -eq 'image/jpeg'
$ep = New-Object System.Drawing.Imaging.EncoderParameters 1
$ep.Param[0] = New-Object System.Drawing.Imaging.EncoderParameter ([System.Drawing.Imaging.Encoder]::Quality), ([long]$JpegQuality)
# The stage sits at (16,42) and is 1368x766 in a 1400x900 window; scale it to 1000x560.
$frames = foreach ($f in Get-ChildItem "$work\*.png" | Sort-Object Name) {
    $img = [System.Drawing.Image]::FromFile($f.FullName)
    $bmp = New-Object System.Drawing.Bitmap 1000, 560
    $g = [System.Drawing.Graphics]::FromImage($bmp); $g.InterpolationMode = 'HighQualityBicubic'
    $g.DrawImage($img, (New-Object System.Drawing.Rectangle 0, 0, 1000, 560), (New-Object System.Drawing.Rectangle 16, 42, 1368, 766), 'Pixel')
    $ms = New-Object IO.MemoryStream; $bmp.Save($ms, $codec, $ep)
    $g.Dispose(); $bmp.Dispose(); $img.Dispose()
    [Convert]::ToBase64String($ms.ToArray())
}

$n = $frames.Count; $total = $n * $SecondsPerSlide
$items = for ($k = 0; $k -lt $n; $k++) {
    "<image class=""f f$k"" href=""data:image/jpeg;base64,$($frames[$k])"" width=""1000"" height=""560""/><text class=""f f$k n"" x=""985"" y=""545"" text-anchor=""end"">$($k + 1) / $n</text>"
}
$css = for ($k = 0; $k -lt $n; $k++) {
    $a = [math]::Round($k * 100 / $n, 3); $b = [math]::Round(($k + 1) * 100 / $n, 3)
    ".f$k{animation-name:k$k}@keyframes k$k{0%,$($a)%{opacity:0}$([math]::Round($a + 0.001, 3))%,$($b)%{opacity:1}$([math]::Round($b + 0.001, 3))%,100%{opacity:0}}"
}
$svg = "<svg xmlns=""http://www.w3.org/2000/svg"" viewBox=""0 0 1000 560"" width=""1000"" height=""560""><style>.f{opacity:0;animation-duration:${total}s;animation-iteration-count:infinite;animation-timing-function:step-end}.n{font:500 13px Consolas,monospace;fill:#6b778c}$($css -join '')</style><rect width=""1000"" height=""560"" fill=""#fbfcfe""/>$($items -join '')<rect x=""0.5"" y=""0.5"" width=""999"" height=""559"" rx=""10"" fill=""none"" stroke=""#c9d1de""/></svg>"
Set-Content -Path $output -Value $svg -NoNewline -Encoding utf8
Remove-Item $work -Recurse -Force -ErrorAction SilentlyContinue
Write-Host "Wrote ${output}: $n slides, $SecondsPerSlide s each ($([math]::Round($total / 60, 1)) min loop), $([math]::Round((Get-Item $output).Length / 1MB, 2)) MB"
