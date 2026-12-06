# Runs ON THE JUMPBOX through Azure Run Command (RunPowerShellScript, Windows PowerShell 5.1), sent by
# Invoke-ProjectRequests in AgentCommon.ps1 when the private Foundry project can't be reached from where the agent
# scripts run. It makes the Foundry REST calls from inside the network and prints a compact result.
#
# __PAYLOAD__ is replaced with base64(gzip(JSON)): { token, requests: [ { method, url, body, select: [paths],
#   waitPath, waitWhile: [values], waitMinutes, noAuth } ] }. Run Command returns at most about 4 KB of output, so only the
# selected fields come back (output_text = the text of a Responses answer), gzipped and base64-encoded.
# Keep this file Windows PowerShell 5.1-compatible and ASCII.

$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

function Expand-Text([string]$b64) {
    $ms = New-Object IO.MemoryStream(, [Convert]::FromBase64String($b64))
    $gz = New-Object IO.Compression.GZipStream($ms, [IO.Compression.CompressionMode]::Decompress)
    (New-Object IO.StreamReader($gz, [Text.Encoding]::UTF8)).ReadToEnd()
}
function Compress-Text([string]$text) {
    $ms = New-Object IO.MemoryStream
    $gz = New-Object IO.Compression.GZipStream($ms, [IO.Compression.CompressionMode]::Compress)
    $bytes = [Text.Encoding]::UTF8.GetBytes($text); $gz.Write($bytes, 0, $bytes.Length); $gz.Close()
    [Convert]::ToBase64String($ms.ToArray())
}
function Get-PathValue($obj, [string]$path) {
    if ($path -eq 'output_text') {
        $parts = @()
        foreach ($o in @($obj.output)) { if ($o.type -eq 'message') { foreach ($c in @($o.content)) { if ($c.type -eq 'output_text') { $parts += $c.text } } } }
        $t = $parts -join ' '
        if ($t.Length -gt 1500) { $t = $t.Substring(0, 1500) }
        return $t
    }
    if ($path -match '^(.+?)\[\]\.(.+)$') {
        # 'data[].version': that field of every item of a list (keeps the output small).
        $listPath = $Matches[1]; $rest = $Matches[2]
        return @(@(Get-PathValue $obj $listPath) | ForEach-Object { Get-PathValue $_ $rest })
    }
    $cur = $obj
    foreach ($p in $path.Split('.')) {
        if ($null -eq $cur) { return $null }
        $prop = $cur.PSObject.Properties[$p]
        if (-not $prop) { return $null }
        $cur = $prop.Value
    }
    return $cur
}
function Send-Request($r, [string]$token) {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $status = 0; $content = ''
    try {
        $h = @{}; if (-not $r.noAuth) { $h.Authorization = "Bearer $token" }   # noAuth: an app of ours, not Foundry
        $a = @{ Uri = $r.url; Method = $r.method; Headers = $h; UseBasicParsing = $true; TimeoutSec = 300 }
        if ($r.body) { $a.Body = [Text.Encoding]::UTF8.GetBytes([string]$r.body); $a.ContentType = 'application/json' }
        $resp = Invoke-WebRequest @a
        # Decode the bytes as UTF-8: Windows PowerShell 5.1 guesses ISO-8859-1 when the response names no charset,
        # which turns characters like the multiplication sign into garbage.
        $status = [int]$resp.StatusCode; $content = [Text.Encoding]::UTF8.GetString($resp.RawContentStream.ToArray())
    } catch [System.Net.WebException] {
        $er = $_.Exception.Response
        if ($er) {
            $status = [int]$er.StatusCode
            try { $content = (New-Object IO.StreamReader($er.GetResponseStream(), [Text.Encoding]::UTF8)).ReadToEnd() } catch { $content = '' }
            if (-not $content -and $_.ErrorDetails) { $content = [string]$_.ErrorDetails.Message }
            if (-not $content) { $content = "HTTP $status $($er.StatusDescription) (no response body)" }
        }
        else { $content = $_.Exception.Message }
    } catch { $content = $_.Exception.Message }
    $sw.Stop()
    $values = @{}
    $json = $null
    if ($content) { try { $json = $content | ConvertFrom-Json } catch { $json = $null } }
    if ($json) { foreach ($s in @($r.select)) { if ($s) { $values[$s] = Get-PathValue $json $s } } }
    $err = $null
    if ($status -lt 200 -or $status -ge 300) { $err = $content; if ($err.Length -gt 600) { $err = $err.Substring(0, 600) } }
    return @{ status = $status; ms = [int]$sw.ElapsedMilliseconds; values = $values; error = $err }
}

$p = (Expand-Text '__PAYLOAD__') | ConvertFrom-Json
$results = @()
foreach ($r in @($p.requests)) {
    $res = Send-Request $r $p.token
    if ($r.waitPath) {
        # Repeat (GET) until the value at waitPath is no longer one of waitWhile, or waitMinutes pass.
        $deadline = (Get-Date).AddMinutes([double]$r.waitMinutes)
        while ((Get-Date) -lt $deadline -and $res.status -lt 300 -and (@($r.waitWhile) -contains [string]$res.values[$r.waitPath])) {
            Start-Sleep -Seconds 15
            $res = Send-Request $r $p.token
        }
    }
    $results += $res
}
Write-Output ('AILZ-RELAY:' + (Compress-Text (ConvertTo-Json @{ results = $results } -Depth 6 -Compress)))
