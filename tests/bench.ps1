# Time the MCP tools of one or two builds on a real phone, over the same stdio path a client uses.
#   powershell -File tests\bench.ps1 -Serial SERIAL -Cli work\dist\tigrmcp.exe [-Baseline old\tigrmcp.exe]
# It taps an empty part of the all-apps search page, so run it only on a phone you may touch.
param([Parameter(Mandatory = $true)][string]$Serial, [Parameter(Mandatory = $true)][string]$Cli, [string]$Baseline = '')

$root = Split-Path $PSScriptRoot -Parent
$adb = Join-Path $env:LOCALAPPDATA 'Android\Sdk\platform-tools\adb.exe'
$utf8 = New-Object Text.UTF8Encoding $false
[Console]::InputEncoding = $utf8

function Invoke-Adb([string]$line) { & $adb -s $Serial shell $line }

function Start-Session([string]$exe) {
    $info = New-Object Diagnostics.ProcessStartInfo
    $info.FileName = (Resolve-Path $exe).Path
    $info.Arguments = "run -s $Serial"
    $info.UseShellExecute = $false
    $info.RedirectStandardInput = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $info.StandardOutputEncoding = $utf8
    $process = [Diagnostics.Process]::Start($info)
    $null = $process.StandardError.ReadToEndAsync()
    return $process
}

function Send-Line($process, [string]$line) {
    $bytes = $utf8.GetBytes($line + "`n")
    $process.StandardInput.BaseStream.Write($bytes, 0, $bytes.Length)
    $process.StandardInput.BaseStream.Flush()
    $task = $process.StandardOutput.ReadLineAsync()
    if (-not $task.Wait(150000)) { throw 'no reply in 150 s' }
    return $task.Result
}

function Get-CallLine([string]$tool, [string]$arguments) {
    return '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"' + $tool + '","arguments":' + $arguments + '}}'
}

# Median and worst of `count` round trips, in milliseconds.
function Measure-Line($process, [string]$line, [int]$count) {
    $times = @()
    foreach ($i in 1..$count) {
        $watch = [Diagnostics.Stopwatch]::StartNew()
        $reply = Send-Line $process $line
        $watch.Stop()
        if ($reply -match '"isError":true|"error":\{') { throw "failed: $($reply.Substring(0, [Math]::Min(200, $reply.Length)))" }
        $times += $watch.Elapsed.TotalMilliseconds
    }
    $sorted = @($times | Sort-Object)
    return [pscustomobject]@{ Median = $sorted[[int][math]::Floor(($sorted.Count - 1) / 2)]; Worst = $sorted[$sorted.Count - 1] }
}

function Invoke-Bench([string]$exe) {
    Invoke-Adb 'rm -f /data/local/tmp/tigr-agent-*; input keyevent HOME; input keyevent HOME; sleep 1; input swipe 540 1600 540 500 300; sleep 2; input tap 540 190; sleep 1; input text zzqqxx; sleep 1' | Out-Null
    $p = Start-Session $exe
    $null = Send-Line $p '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}'
    $info = Send-Line $p (Get-CallLine 'device_info' '{}')
    $version = [regex]::Match($info, 'agent=([0-9.]+)').Groups[1].Value
    $null = Send-Line $p (Get-CallLine 'save_template' '{"name":"bench","region":"0,126,1080,126"}')
    $shot = Send-Line $p (Get-CallLine 'screenshot' '{"region":"0,100,400,300"}')
    $png = [regex]::Match($shot, '"data":"([^"]+)"').Groups[1].Value

    $result = [ordered]@{}
    $result['click (tap)'] = Measure-Line $p (Get-CallLine 'tap' '{"x":540,"y":1500}') 30
    $result['swipe 100 ms'] = Measure-Line $p (Get-CallLine 'swipe' '{"x1":540,"y1":1700,"x2":540,"y2":1500,"duration_ms":100}') 15
    $watch = [Diagnostics.Stopwatch]::StartNew()
    foreach ($i in 1..100) { $null = Send-Line $p (Get-CallLine 'tap' ('{"x":' + (100 + $i * 8) + ',"y":1500}')) }
    $total = $watch.Elapsed.TotalMilliseconds
    $result['100 clicks in a row'] = [pscustomobject]@{ Median = $total; Worst = $total }
    $result['device_info'] = Measure-Line $p (Get-CallLine 'device_info' '{}') 10
    $result['screenshot full'] = Measure-Line $p (Get-CallLine 'screenshot' '{}') 10
    $result['screenshot region 400x300'] = Measure-Line $p (Get-CallLine 'screenshot' '{"region":"0,100,400,300"}') 10
    $result['screenshot scale 2'] = Measure-Line $p (Get-CallLine 'screenshot' '{"scale":2}') 10
    $result['find_image by name'] = Measure-Line $p (Get-CallLine 'find_image' '{"name":"bench"}') 10
    $result["find_image with base64 ($([int]($png.Length / 1024)) KB)"] = Measure-Line $p (Get-CallLine 'find_image' ('{"template_base64":"' + $png + '"}')) 3
    $result['ui_dump'] = Measure-Line $p (Get-CallLine 'ui_dump' '{}') 5
    $result['20 KB request'] = Measure-Line $p ('{"jsonrpc":"2.0","id":1,"method":"ping","params":{"pad":"' + ('a' * 20000) + '"}}') 3
    $result['100 KB request'] = Measure-Line $p ('{"jsonrpc":"2.0","id":1,"method":"ping","params":{"pad":"' + ('a' * 100000) + '"}}') 3
    $p.StandardInput.Close()
    $p.WaitForExit(10000) | Out-Null
    Invoke-Adb 'rm -rf /data/local/tmp/tigr-templates/bench.png; input keyevent HOME' | Out-Null
    return [pscustomobject]@{ Version = $version; Result = $result }
}

$new = Invoke-Bench $Cli
$old = $null
if ($Baseline -ne '') { $old = Invoke-Bench $Baseline }

$lines = @("# Benchmark", '', "Phone: $Serial. Median round trip in ms through ``tigrmcp run`` (worst in brackets).", '')
if ($old) {
    $lines += "| Operation | v$($old.Version) | v$($new.Version) | Speed-up |"
    $lines += '|---|---|---|---|'
    foreach ($key in $new.Result.Keys) {
        $n = $new.Result[$key]
        $o = @($old.Result.Values)[@($new.Result.Keys).IndexOf($key)]
        $lines += '| {0} | {1:N0} ({2:N0}) | {3:N0} ({4:N0}) | {5:N1}x |' -f $key, $o.Median, $o.Worst, $n.Median, $n.Worst, ($o.Median / $n.Median)
    }
} else {
    $lines += "| Operation | v$($new.Version) |"
    $lines += '|---|---|'
    foreach ($key in $new.Result.Keys) { $n = $new.Result[$key]; $lines += '| {0} | {1:N0} ({2:N0}) |' -f $key, $n.Median, $n.Worst }
}
[IO.File]::WriteAllLines((Join-Path $root 'work\bench.md'), [string[]]$lines, $utf8)
$lines
