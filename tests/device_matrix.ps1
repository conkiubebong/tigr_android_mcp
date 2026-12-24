# Test matrix against a real phone. It sends real input (taps, swipes, keys, text in the
# launcher search box), so run it only on a device you may touch.
#   powershell -File tests\device_matrix.ps1 -Serial SERIAL
param([Parameter(Mandatory = $true)][string]$Serial)

$root = Split-Path $PSScriptRoot -Parent
$dist = Join-Path $root 'work\dist'
$cli = Join-Path $dist 'tigrmcp.exe'
$adb = Join-Path $env:LOCALAPPDATA 'Android\Sdk\platform-tools\adb.exe'
$report = Join-Path $root 'work\matrix-report.md'
$utf8 = New-Object Text.UTF8Encoding $false
# Without this .NET puts a BOM in front of the first line written to a child's stdin.
[Console]::InputEncoding = $utf8
$script:rows = New-Object Collections.ArrayList
$script:ident = 0

function Add-Row($group, $name, $ok, $ms, $note) {
    $note = ("$note" -replace '\s+', ' ' -replace '\|', '/')
    if ($note.Length -gt 140) { $note = $note.Substring(0, 140) }
    [void]$script:rows.Add([pscustomobject]@{ Group = $group; Name = $name; Ok = $ok; Ms = $ms; Note = $note })
    $mark = 'FAIL'; if ($ok) { $mark = 'ok  ' }
    Write-Host "$mark $group | $name | $ms ms | $note"
}

# Exact command line, no PowerShell argument rewriting.
function ConvertTo-Arg([string]$value) {
    if ($value -ne '' -and $value -notmatch '[\s"]') { return $value }
    $escaped = $value -replace '(\\*)"', '$1$1\"' -replace '(\\+)$', '$1$1'
    return '"' + $escaped + '"'
}

function Start-Tool([string]$exe, [string[]]$arguments) {
    $info = New-Object Diagnostics.ProcessStartInfo
    $info.FileName = $exe
    $info.Arguments = ($arguments | ForEach-Object { ConvertTo-Arg $_ }) -join ' '
    $info.UseShellExecute = $false
    $info.RedirectStandardInput = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $info.StandardOutputEncoding = $utf8
    $info.StandardErrorEncoding = $utf8
    return [Diagnostics.Process]::Start($info)
}

function Invoke-Tool([string]$exe, [string[]]$arguments) {
    $process = Start-Tool $exe $arguments
    $process.StandardInput.Close()
    $err = $process.StandardError.ReadToEndAsync()
    $out = $process.StandardOutput.ReadToEnd()
    $process.WaitForExit()
    return [pscustomobject]@{ Code = $process.ExitCode; Out = $out; Err = $err.Result }
}

# ---- MCP over stdio: one long-lived session ----
$mcp = Start-Tool $cli @('run', '-s', $Serial)
$mcpErr = $mcp.StandardError.ReadToEndAsync()

function Send-Line([string]$line) {
    $bytes = $utf8.GetBytes($line + "`n")
    $mcp.StandardInput.BaseStream.Write($bytes, 0, $bytes.Length)
    $mcp.StandardInput.BaseStream.Flush()
}

function Read-Reply {
    $task = $mcp.StandardOutput.ReadLineAsync()
    if (-not $task.Wait(150000)) { throw 'no reply in 150 s' }
    return $task.Result
}

function Request([string]$method, [string]$params = '{}') {
    $script:ident++
    Send-Line ('{"jsonrpc":"2.0","id":' + $script:ident + ',"method":"' + $method + '","params":' + $params + '}')
    return Read-Reply
}

# Returns text, error flag, image bytes and time of one tools/call.
function Call([string]$tool, [hashtable]$arguments = @{}) {
    $json = ConvertTo-Json $arguments -Compress
    $watch = [Diagnostics.Stopwatch]::StartNew()
    $line = Request 'tools/call' ('{"name":"' + $tool + '","arguments":' + $json + '}')
    $ms = $watch.ElapsedMilliseconds
    $text = ''; $bad = $true; $image = $null
    if ($line) {
        $textParts = [regex]::Matches($line, '"type":"text","text":("(?:[^"\\]|\\.)*")')
        foreach ($m in $textParts) { $text += (ConvertFrom-Json ('{"v":' + $m.Groups[1].Value + '}')).v }
        $bad = $line -match '"isError":true' -or $line -match '"error":\{'
        $data = [regex]::Match($line, '"data":"([A-Za-z0-9+/=]+)"')
        if ($data.Success) { $image = [Convert]::FromBase64String($data.Groups[1].Value) }
    }
    return [pscustomobject]@{ Text = $text; Error = $bad; Image = $image; Ms = $ms; Raw = $line }
}

# One row: the call must (not) fail and its text must match $want.
function Check($group, $name, $tool, $arguments, [bool]$fails, $want = '.') {
    $r = Call $tool $arguments
    Add-Row $group $name (($r.Error -eq $fails) -and ($r.Text -match $want)) $r.Ms $r.Text
    return
}

function Get-PngSize($bytes) {
    if ($null -eq $bytes -or $bytes.Length -lt 24 -or $bytes[1] -ne 80) { return 'none' }
    $w = $bytes[16] * 16777216 + $bytes[17] * 65536 + $bytes[18] * 256 + $bytes[19]
    $h = $bytes[20] * 16777216 + $bytes[21] * 65536 + $bytes[22] * 256 + $bytes[23]
    return "${w}x$h"
}

function Invoke-Shot($name, $arguments, $size) {
    $r = Call 'screenshot' $arguments
    $got = Get-PngSize $r.Image
    Add-Row 'screenshot' $name ($got -eq $size) $r.Ms "png=$got want=$size bytes=$($r.Image.Length) $($r.Text)"
}

function Invoke-Adb([string]$line) { return (Invoke-Tool $adb @('-s', $Serial, 'shell', $line)).Out.Trim() }

# ---- protocol ----
$line = Request 'initialize' '{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"matrix","version":"1"}}'
Add-Row 'protocol' 'initialize' ($line -match '"serverInfo"' -and $line -match '2025-06-18') 0 $line
Send-Line '{"jsonrpc":"2.0","method":"notifications/initialized"}'
$line = Request 'ping'
Add-Row 'protocol' 'notification silent, then ping' ($line -match ('"id":' + $script:ident + ',"result":\{\}')) 0 $line
$line = Request 'tools/list'
$names = [regex]::Matches($line, '"name":"([a-z_]+)","description"') | ForEach-Object { $_.Groups[1].Value }
Add-Row 'protocol' 'tools/list has 32 tools' ($names.Count -eq 32) 0 ($names -join ',')
$line = Request 'no/such'
Add-Row 'protocol' 'unknown method -32601' ($line -match '-32601') 0 $line
Send-Line '{"jsonrpc":'
$line = Read-Reply
Add-Row 'protocol' 'broken JSON -32700' ($line -match '-32700') 0 $line
Send-Line '{"jsonrpc":"2.0","id":"abc","method":"ping"}'
$line = Read-Reply
Add-Row 'protocol' 'string id echoed' ($line -match '"id":"abc"') 0 $line
Check 'protocol' 'unknown tool' 'nosuch' @{} $true 'unknown tool'

# DaoMai leaves some strings unterminated depending on their length, so sweep lengths.
$bad = @()
foreach ($n in 1..96) {
    $id = 'a' * $n
    Send-Line ('{"jsonrpc":"2.0","id":"' + $id + '","method":"ping"}')
    if ((Read-Reply) -cne ('{"jsonrpc":"2.0","id":"' + $id + '","result":{}}')) { $bad += $n }
}
Add-Row 'strings' 'reply exact for id length 1..96' ($bad.Count -eq 0) 0 "bad=$($bad -join ',')"
$bad = @()
foreach ($n in 1..48) {
    $name = 'z' * $n
    $saved = Call 'save_template' @{ name = $name; region = '0,0,20,20' }
    if ($saved.Error -or $saved.Text -cne "saved template $name 20x20") { $bad += $n }
}
Add-Row 'strings' 'save_template name length 1..48' ($bad.Count -eq 0) 0 "bad=$($bad -join ',')"
$files = Invoke-Adb 'ls /data/local/tmp/tigr-templates | grep -v ^matrix_'
$odd = @($files -split "\r?\n" | Where-Object { $_ -ne '' -and $_ -cnotmatch '^z{1,48}\.png$' })
Add-Row 'strings' 'file names on disk are clean' ($odd.Count -eq 0) 0 "odd=$($odd -join ',')"
Invoke-Adb 'rm -f /data/local/tmp/tigr-templates/z*' | Out-Null

# ---- known start screen ----
Invoke-Adb 'input keyevent HOME; input keyevent HOME; sleep 1' | Out-Null

# ---- device_info ----
$r = Call 'device_info'
Add-Row 'device_info' 'fields' ($r.Text -match 'model=\S+' -and $r.Text -match 'screen=\d+x\d+' -and $r.Text -match 'abi=arm') $r.Ms $r.Text
$sw = 1080; $sh = 2340
if ($r.Text -match 'screen=(\d+)x(\d+)') { $sw = [int]$Matches[1]; $sh = [int]$Matches[2] }

# ---- screenshot ----
Invoke-Shot 'full screen' @{} "${sw}x$sh"
Invoke-Shot 'region px' @{ region = '10,20,300,200' } '300x200'
Invoke-Shot 'region percent' @{ region = '0,0,50%,25%' } "$([int][math]::Floor($sw / 2))x$([int][math]::Floor($sh / 4))"
Invoke-Shot 'region 1x1' @{ region = '0,0,1,1' } '1x1'
Invoke-Shot 'scale 2' @{ scale = 2 } "$([int][math]::Floor($sw / 2))x$([int][math]::Floor($sh / 2))"
Invoke-Shot 'scale 8' @{ region = '0,0,800,800'; scale = 8 } '100x100'
Check 'screenshot' 'scale 0 rejected' 'screenshot' @{ scale = 0 } $true
Check 'screenshot' 'scale 9 rejected' 'screenshot' @{ scale = 9 } $true
Check 'screenshot' 'region text rejected' 'screenshot' @{ region = 'abc' } $true
Check 'screenshot' 'region 3 numbers rejected' 'screenshot' @{ region = '1,2,3' } $true
Check 'screenshot' 'region outside screen rejected' 'screenshot' @{ region = '5000,5000,10,10' } $true
Check 'screenshot' 'region zero size rejected' 'screenshot' @{ region = '0,0,0,0' } $true

# ---- ui_dump ----
Check 'ui_dump' 'full' 'ui_dump' @{} $false 'bounds='
Check 'ui_dump' 'region header' 'ui_dump' @{ region = '0,0,100%,50%' } $false "region=0,0,$sw,"
foreach ($mode in 'intersects', 'center', 'inside') { Check 'ui_dump' "mode $mode" 'ui_dump' @{ region = '0,50%,100%,50%'; mode = $mode } $false 'screen=' }
Check 'ui_dump' 'bad mode rejected' 'ui_dump' @{ mode = 'zzz' } $true
$r = Call 'ui_dump' @{ all = $true }; $full = (Call 'ui_dump').Text
Add-Row 'ui_dump' 'all lists at least as much' ($r.Text.Length -ge $full.Length) $r.Ms "all=$($r.Text.Length) default=$($full.Length) chars"
$r = Call 'ui_dump' @{ contains = 'zzqqxx-nothing' }
Add-Row 'ui_dump' 'contains no match' (-not $r.Error -and $r.Text -notmatch 'bounds=') $r.Ms $r.Text

# ---- templates ----
$area = "0,$([int]($sh * 0.4)),$sw,200"
$icon = [regex]::Match((Call 'ui_dump' @{ contains = 'Play Store' }).Text, 'bounds=(\d+),(\d+),(\d+),(\d+)')
$area = '40,40%,300,200'
if ($icon.Success) { $area = ($icon.Groups[1..4] | ForEach-Object { $_.Value }) -join ',' }
Check 'find_image' 'save_template' 'save_template' @{ name = 'matrix_a'; region = $area } $false
Check 'find_image' 'find saved' 'find_image' @{ name = 'matrix_a' } $false 'score'
Check 'find_image' 'region without it' 'find_image' @{ name = 'matrix_a'; region = '0,80%,100%,20%' } $false
$shot = Call 'screenshot' @{ region = $area }
if ($shot.Image) { Check 'find_image' 'template_base64' 'find_image' @{ template_base64 = [Convert]::ToBase64String($shot.Image) } $false 'score' }
Check 'find_image' 'unknown name rejected' 'find_image' @{ name = 'nope_nope' } $true
Check 'find_image' 'path in name rejected' 'save_template' @{ name = '../x'; region = '0,0,10,10' } $true
Check 'find_image' 'empty name rejected' 'save_template' @{ name = ''; region = '0,0,10,10' } $true
Check 'find_image' 'bad base64 rejected' 'find_image' @{ template_base64 = '!!!!' } $true
Check 'find_image' 'base64 not a PNG rejected' 'find_image' @{ template_base64 = 'aGVsbG8gd29ybGQ=' } $true
Check 'find_image' 'tolerance 999 rejected' 'find_image' @{ name = 'matrix_a'; tolerance = 999 } $true
Check 'find_image' 'max_results 3' 'find_image' @{ name = 'matrix_a'; max_results = 3 } $false
Check 'find_image' 'timeout while absent' 'find_image' @{ name = 'matrix_a'; region = '0,80%,100%,20%'; timeout_ms = 2000 } $false

# ---- wait_screen ----
Check 'wait_screen' 'stable' 'wait_screen' @{ mode = 'stable'; timeout_ms = 8000 } $false 'stable after'
Check 'wait_screen' 'change times out' 'wait_screen' @{ mode = 'change'; region = '0,50%,100%,10%'; timeout_ms = 1500 } $false 'timeout after'
Check 'wait_screen' 'bad mode rejected' 'wait_screen' @{ mode = 'zzz' } $true
Check 'wait_screen' 'timeout too long rejected' 'wait_screen' @{ timeout_ms = 999999 } $true
Check 'wait_screen' 'bad region rejected' 'wait_screen' @{ region = 'x' } $true

# ---- input: arguments ----
Check 'input' 'tap missing y' 'tap' @{ x = 1 } $true 'missing argument'
Check 'input' 'tap negative rejected' 'tap' @{ x = -5; y = 10 } $true 'outside the screen'
Check 'input' 'swipe missing' 'swipe' @{ x1 = 1; y1 = 1 } $true 'missing argument'
Check 'input' 'swipe negative duration rejected' 'swipe' @{ x1 = 1; y1 = 1; x2 = 2; y2 = 2; duration_ms = -1 } $true
Check 'input' 'long_press huge duration rejected' 'long_press' @{ x = 1; y = 1; duration_ms = 99999999 } $true
Check 'input' 'key unknown name rejected' 'key' @{ key = 'no such key' } $true
$r = Call 'key' @{ key = 'HOME;touch /data/local/tmp/tigr-inj' }
$seen = Invoke-Adb 'ls /data/local/tmp/tigr-inj 2>/dev/null'
Add-Row 'input' 'key shell injection blocked' ($r.Error -and $seen -eq '') $r.Ms $r.Text
Check 'input' 'type_text non-ASCII rejected' 'type_text' @{ text = "ti$([char]0x1EBF)ng" } $true

# ---- input: effect on the phone ----
Invoke-Adb 'am start -a android.settings.SETTINGS; sleep 2' | Out-Null
Call 'swipe' @{ x1 = 540; y1 = 700; x2 = 540; y2 = 2000 } | Out-Null
Call 'wait_screen' @{ mode = 'stable' } | Out-Null
$before = (Call 'ui_dump').Text
Check 'input' 'swipe scrolls' 'swipe' @{ x1 = 540; y1 = 1800; x2 = 540; y2 = 900; duration_ms = 500 } $false 'swiped'
Call 'wait_screen' @{ mode = 'stable' } | Out-Null
$after = (Call 'ui_dump').Text
Add-Row 'input' 'swipe changed the list' ($before -ne $after) 0 'dump before vs after'
$m = [regex]::Match($after, 'TextView "([^"]+)" id=title bounds=\S+ tap=(\d+),(\d+)')
if ($m.Success) {
    Check 'input' "tap row $($m.Groups[1].Value)" 'tap' @{ x = [int]$m.Groups[2].Value; y = [int]$m.Groups[3].Value } $false 'clicked .* via uinput'
    Call 'wait_screen' @{ mode = 'stable' } | Out-Null
    $inside = (Call 'ui_dump').Text
    Add-Row 'input' 'tap opened a page' ($inside -ne $after) 0 $m.Groups[1].Value
    Check 'input' 'key BACK' 'key' @{ key = 'BACK' } $false 'BACK'
    Call 'wait_screen' @{ mode = 'stable' } | Out-Null
} else { Add-Row 'input' 'tap a settings row' $false 0 'no row found' }
Check 'input' 'key numeric 3 (HOME)' 'key' @{ key = '3' } $false
Call 'wait_screen' @{ mode = 'stable' } | Out-Null
$home1 = (Call 'ui_dump').Text
Check 'input' 'long_press empty launcher' 'long_press' @{ x = 540; y = 1500; duration_ms = 900 } $false 'long-clicked .* via uinput'
Call 'wait_screen' @{ mode = 'stable' } | Out-Null
Add-Row 'input' 'long_press changed the screen' ((Call 'ui_dump').Text -ne $home1) 0 'launcher edit mode expected'
Call 'key' @{ key = 'BACK' } | Out-Null
Call 'key' @{ key = 'HOME' } | Out-Null
Call 'wait_screen' @{ mode = 'stable' } | Out-Null
# The all-apps search field: swiping up is more reliable than the home screen search bar.
Call 'swipe' @{ x1 = 540; y1 = 1600; x2 = 540; y2 = 500 } | Out-Null
Call 'wait_screen' @{ mode = 'stable' } | Out-Null
$search = [regex]::Match((Call 'ui_dump').Text, '(?m)^EditText .*tap=(\d+),(\d+)')
if ($search.Success) {
    Call 'tap' @{ x = [int]$search.Groups[1].Value; y = [int]$search.Groups[2].Value } | Out-Null
    Call 'wait_screen' @{ mode = 'stable' } | Out-Null
    $samples = [ordered]@{
        'space'          = 'hello world'
        'quotes'         = 'a''b"c'
        'shell chars'    = '$(id);&|<>`\*?~#'
        'percent s'      = '100%s %d'
        'leading dash'   = '-n --help'
    }
    foreach ($key in $samples.Keys) {
        Invoke-Adb 'input keycombination CTRL_LEFT A; input keyevent DEL' | Out-Null
        $sent = Call 'type_text' @{ text = $samples[$key] }
        Start-Sleep -Milliseconds 700
        $dump = (Call 'ui_dump').Text
        $field = [regex]::Match($dump, '(?m)^EditText "(.*)"( id=| bounds=)').Groups[1].Value
        Add-Row 'type_text' $key ($field -ceq $samples[$key]) $sent.Ms "sent=[$($samples[$key])] field=[$field] reply=$($sent.Text)"
    }
    Invoke-Adb 'input keycombination CTRL_LEFT A; input keyevent DEL' | Out-Null
} else { Add-Row 'type_text' 'find launcher search box' $false 0 'no search field in all apps' }
Invoke-Adb 'input keyevent HOME' | Out-Null

$mcp.StandardInput.Close()
Add-Row 'protocol' 'server exits on stdin EOF' ($mcp.WaitForExit(10000)) 0 "exit=$($mcp.ExitCode)"

# ---- v0.2: a second session with the raw touch tool ----
$mcp = Start-Tool $cli @('run', '-s', $Serial, '--tools', 'full')
$mcpErr = $mcp.StandardError.ReadToEndAsync()
Request 'initialize' '{"protocolVersion":"2025-06-18"}' | Out-Null
$line = Request 'tools/list'
$count = [regex]::Matches($line, '"name":"([a-z_]+)","description"').Count
Add-Row 'v2' '--tools full adds touch_events' ($count -eq 33 -and $line -match '"touch_events"') 0 "tools=$count"
Check 'v2' 'device_info reports uinput' 'device_info' @{} $false 'touch=uinput'

function Get-Field { return [regex]::Match((Call 'dump_hierarchy').Text, '(?m)^EditText "(.*)"( desc=| id=| bounds=)').Groups[1].Value }
function Open-Search {
    Invoke-Adb 'input keyevent HOME; input keyevent HOME; sleep 1' | Out-Null
    Call 'swipe' @{ fx = 540; fy = 1600; tx = 540; ty = 500 } | Out-Null
    Call 'wait_element' @{ className = 'EditText'; timeout = 8 } | Out-Null
    Call 'click_element' @{ className = 'EditText' } | Out-Null
}
# Touch events exactly as the kernel saw them, while $action runs.
function Watch-Touch([scriptblock]$action) {
    $node = Invoke-Adb 'getevent -pl 2>/dev/null | grep -B1 tigr-touch | grep -o "/dev/input/event[0-9]*" | head -1'
    $watcher = Start-Tool $adb @('-s', $Serial, 'shell', "timeout 3 getevent -l $node")
    Start-Sleep -Milliseconds 700
    & $action
    $events = $watcher.StandardOutput.ReadToEnd()
    $watcher.WaitForExit()
    return $events
}

Open-Search
Check 'v2' 'find_element by class' 'find_element' @{ className = 'EditText' } $false '^1 found'
Check 'v2' 'find_element none' 'find_element' @{ text = 'zzz-nothing' } $false '^0 found'
Check 'v2' 'selector required' 'find_element' @{} $true 'give a selector'
Check 'v2' 'click_element missing' 'click_element' @{ text = 'zzz-nothing' } $true 'no element matches'
Check 'v2' 'wait_element present' 'wait_element' @{ className = 'EditText'; timeout = 5 } $false '^present'
Check 'v2' 'wait_element gone' 'wait_element' @{ text = 'zzz-nothing'; gone = $true; timeout = 5 } $false '^gone'
Check 'v2' 'wait_element times out' 'wait_element' @{ text = 'zzz-nothing'; timeout = 1 } $false '^timeout'
Check 'v2' 'set_text' 'set_text' @{ className = 'EditText'; value = 'mmmmmmmmmm' } $false 'set text'
$value = Get-Field
Add-Row 'v2' 'set_text reached the field' ($value -ceq 'mmmmmmmmmm') 0 $value
$box = [regex]::Match((Call 'find_element' @{ className = 'EditText' }).Text, 'tap=(\d+),(\d+)')
$bx = [int]$box.Groups[1].Value - 60; $by = [int]$box.Groups[2].Value

$selected = 0
foreach ($i in 1..10) {
    Call 'send_keys' @{ text = 'mmmmmmmmmm'; clear = $true } | Out-Null
    Start-Sleep -Milliseconds 400
    Call 'double_click' @{ x = $bx; y = $by } | Out-Null
    Start-Sleep -Milliseconds 400
    Call 'send_keys' @{ text = 'X' } | Out-Null
    if ((Get-Field) -ceq 'X') { $selected++ }
}
Add-Row 'v2' 'double_click selects the word, 10 runs' ($selected -eq 10) 0 "$selected/10"
Call 'send_keys' @{ text = 'abc'; clear = $true } | Out-Null
Check 'v2' 'press keys together' 'press' @{ keys = @('CTRL_LEFT', 'A') } $false 'KEYCODE_CTRL_LEFT\+KEYCODE_A'
Call 'send_keys' @{ text = 'Z' } | Out-Null
$value = Get-Field
Add-Row 'v2' 'CTRL+A then typing replaces all' ($value -ceq 'Z') 0 $value
Check 'v2' 'press one key in keys rejected' 'press' @{ keys = @('A') } $true '2\.\.4'
Check 'v2' 'send_keys clear with empty text' 'send_keys' @{ text = ''; clear = $true } $false 'typed 0'

# 40 clicks on an empty part of the search page, compared with what the kernel reports.
Call 'send_keys' @{ text = 'zzqqxx'; clear = $true } | Out-Null
$points = @(); foreach ($i in 0..39) { $points += , @((60 + ($i * 137) % 960), (700 + ($i * 211) % 1200)) }
$events = Watch-Touch { foreach ($p in $points) { Call 'click' @{ x = $p[0]; y = $p[1] } | Out-Null } }
$xs = [regex]::Matches($events, 'ABS_MT_POSITION_X\s+([0-9a-f]+)') | ForEach-Object { [Convert]::ToInt32($_.Groups[1].Value, 16) }
$ys = [regex]::Matches($events, 'ABS_MT_POSITION_Y\s+([0-9a-f]+)') | ForEach-Object { [Convert]::ToInt32($_.Groups[1].Value, 16) }
$exact = 0
$seenPoints = @{}
# The kernel drops an axis value equal to the previous one, so follow the last seen value.
$lastX = -1; $lastY = -1; $downs = 0; $pressed = $false
foreach ($l in ($events -split "\n")) {
    if ($l -match 'ABS_MT_POSITION_X\s+([0-9a-f]+)') { $lastX = [Convert]::ToInt32($Matches[1], 16) }
    elseif ($l -match 'ABS_MT_POSITION_Y\s+([0-9a-f]+)') { $lastY = [Convert]::ToInt32($Matches[1], 16) }
    elseif ($l -match 'BTN_TOUCH\s+DOWN') { $pressed = $true }
    elseif ($l -match 'SYN_REPORT' -and $pressed) { if ($downs -lt 40 -and $lastX -eq $points[$downs][0] -and $lastY -eq $points[$downs][1]) { $exact++ }; $downs++; $pressed = $false }
}
Add-Row 'v2' '40 clicks arrive at the exact pixel' ($downs -eq 40 -and $exact -eq 40) 0 "downs=$downs exact=$exact"
Check 'v2' 'ratio coordinates' 'click' @{ x = 0.5; y = 0.9 } $false 'clicked 540,2106'

$events = Watch-Touch { $script:pinch = Call 'pinch' @{ cx = 540; cy = 1400; from = 200; to = 600; duration = 0.3 } }
$slots = @([regex]::Matches($events, 'ABS_MT_SLOT\s+([0-9a-f]+)') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
$ids = [regex]::Matches($events, 'ABS_MT_TRACKING_ID\s+0000').Count
Add-Row 'v2' 'pinch puts two fingers down' (-not $pinch.Error -and $ids -eq 2 -and $slots.Count -ge 2) $pinch.Ms "fingers=$ids slots=$($slots -join '+') $($pinch.Text)"
$events = Watch-Touch { $script:touch = Call 'touch_events' @{ events = @(@{ a = 'down'; x = 300; y = 1500 }, @{ a = 'down'; id = 1; x = 700; y = 1500; wait = 0.05 }, @{ a = 'up' }, @{ a = 'up'; id = 1 }) } }
Add-Row 'v2' 'touch_events two fingers' (-not $touch.Error -and [regex]::Matches($events, 'ABS_MT_TRACKING_ID\s+0000').Count -eq 2) $touch.Ms $touch.Text
Check 'v2' 'touch_events up without down' 'touch_events' @{ events = @(@{ a = 'up'; x = 1; y = 1 }, @{ a = 'up' }) } $true 'without down'
Check 'v2' 'touch_events never lifted' 'touch_events' @{ events = @(@{ a = 'down'; x = 1; y = 1 }) } $true 'never lifted'
Check 'v2' 'pinch off screen rejected' 'pinch' @{ from = 10; to = 1079; cx = 100 } $true 'leave the screen'
Check 'v2' 'swipe_points' 'swipe_points' @{ points = @(@(200, 1800), @(800, 1800), @(800, 1200)); duration = 0.3 } $false 'through 3 points'
Check 'v2' 'swipe_points one point rejected' 'swipe_points' @{ points = @(, @(1, 1)) } $true '2\.\.50'
Check 'v2' 'drag' 'drag' @{ sx = 540; sy = 1800; ex = 540; ey = 1500; duration = 0.3 } $false 'dragged .* via uinput'
$watch = [Diagnostics.Stopwatch]::StartNew()
$r = Call 'long_click' @{ x = 540; y = 1900; duration = 1.2 }
Add-Row 'v2' 'long_click lasts its duration' (-not $r.Error -and $watch.ElapsedMilliseconds -ge 1200 -and $watch.ElapsedMilliseconds -lt 1700) $watch.ElapsedMilliseconds $r.Text

# apps and system
Check 'v2' 'app_start settings' 'app_start' @{ package = 'com.android.settings' } $false 'started com.android.settings/'
Start-Sleep -Seconds 2
Check 'v2' 'app_current is settings' 'app_current' @{} $false 'package=com\.android\.settings'
Check 'v2' 'app_stop settings' 'app_stop' @{ package = 'com.android.settings' } $false 'stopped'
Start-Sleep -Seconds 1
Check 'v2' 'app_current left settings' 'app_current' @{} $false 'package=(?!com\.android\.settings\b)'
Check 'v2' 'app_list system' 'app_list' @{ system = $true } $false 'com\.android\.settings'
Check 'v2' 'app_list user' 'app_list' @{} $false
Check 'v2' 'app_start not installed' 'app_start' @{ package = 'no.such.app' } $true 'not installed'
Check 'v2' 'package injection rejected' 'app_stop' @{ package = 'a;reboot' } $true 'only letters'
Check 'v2' 'app_clear not installed' 'app_clear' @{ package = 'no.such.app' } $true 'not installed'
Check 'v2' 'open_notification' 'open_notification' @{} $false 'opened'
Check 'v2' 'close notification' 'open_notification' @{ close = $true } $false 'closed'
Check 'v2' 'screen_on' 'screen_on' @{} $false 'WAKEUP'
Check 'v2' 'dump_hierarchy xml' 'dump_hierarchy' @{ xml = $true } $false '<hierarchy'
Invoke-Adb 'input keyevent HOME; sleep 1' | Out-Null
$icon = Call 'find_element' @{ text = 'Play Store' }
$b = [regex]::Match($icon.Text, 'bounds=(\d+,\d+,\d+,\d+)')
Call 'save_template' @{ name = 'matrix_icon'; region = $b.Groups[1].Value } | Out-Null
Check 'v2' 'click_image opens the app' 'click_image' @{ name = 'matrix_icon'; timeout = 5 } $false 'score=1000 via uinput'
Start-Sleep -Seconds 3
Check 'v2' 'app_current after click_image' 'app_current' @{} $false 'package=com\.android\.vending'
Call 'app_stop' @{ package = 'com.android.vending' } | Out-Null
Check 'v2' 'click_image absent' 'click_image' @{ name = 'matrix_icon'; region = '0,0,100%,10%' } $true 'image not found'

# text by OCR, compared with what Android reports for the same screen
Invoke-Adb 'am force-stop com.android.settings; am start -a android.settings.SETTINGS; sleep 2' | Out-Null
Call 'wait_screen' @{ mode = 'stable' } | Out-Null
$truth = @([regex]::Matches((Call 'dump_hierarchy').Text, 'TextView "([^"]+)" id=title') | ForEach-Object { $_.Groups[1].Value })
$page = Call 'screen_text'
Add-Row 'ocr' 'screen_text reads the screen' (-not $page.Error -and $page.Text -match 'lines=\d\d') $page.Ms (($page.Text -split "\n")[0])
$hit = @($truth | Where-Object { $page.Text -match ('(?m)^' + [regex]::Escape($_) + '  tap=') })
Add-Row 'ocr' 'row titles read exactly' ($truth.Count -ge 3 -and $hit.Count -ge [math]::Ceiling($truth.Count * 0.8)) 0 "$($hit.Count)/$($truth.Count): missed $(($truth | Where-Object { $hit -notcontains $_ }) -join '; ')"
if ($truth.Count -ge 2) {
    $title = $truth[1]
    Check 'ocr' 'find_text' 'find_text' @{ text = $title } $false '^[1-9] found'
    Check 'ocr' 'find_text ignores case' 'find_text' @{ text = $title.ToUpper() } $false '^[1-9] found'
    Check 'ocr' 'find_text in region without it' 'find_text' @{ text = $title; region = '0,0,100%,5%' } $false '^0 found'
    $listed = Call 'screen_text' @{ words = $true }
    Add-Row 'ocr' 'screen_text lists words' (-not $listed.Error -and $listed.Text -match '(?m)^  \S+  tap=\d+,\d+ bounds=') $listed.Ms (($listed.Text -split "\n").Count)
    # the last word of a row title: its tap point must be inside that title, right of its centre
    $dump = (Call 'dump_hierarchy').Text
    $titles = [regex]::Matches($dump, 'TextView "([^"]+ [^" ]{4,})" id=title bounds=(\d+),(\d+),(\d+),(\d+)')
    if ($titles.Count -gt 0) {
        $row = $titles[0]
        $last = ($row.Groups[1].Value -split ' ')[-1]
        $hit = Call 'find_text' @{ text = $last }
        $taps = [regex]::Matches($hit.Text, 'tap=(\d+),(\d+)')
        $in = @($taps | Where-Object { [int]$_.Groups[1].Value -ge [int]$row.Groups[2].Value -and [int]$_.Groups[1].Value -le ([int]$row.Groups[2].Value + [int]$row.Groups[4].Value) -and [int]$_.Groups[2].Value -ge [int]$row.Groups[3].Value -and [int]$_.Groups[2].Value -le ([int]$row.Groups[3].Value + [int]$row.Groups[5].Value) })
        Add-Row 'ocr' 'find_text taps the word inside its row' ($in.Count -ge 1) $hit.Ms "'$last' of '$($row.Groups[1].Value)' $($row.Groups[2].Value),$($row.Groups[3].Value),$($row.Groups[4].Value),$($row.Groups[5].Value): $($hit.Text)"
    }
    $before = (Call 'dump_hierarchy').Text
    Check 'ocr' 'click_text' 'click_text' @{ text = $title } $false '^clicked .* via uinput'
    Start-Sleep -Seconds 2
    Add-Row 'ocr' 'click_text opened the page' ((Call 'dump_hierarchy').Text -ne $before) 0 $title
    Call 'press' @{ key = 'BACK' } | Out-Null
}
Check 'ocr' 'find_text absent' 'find_text' @{ text = 'zzz-nothing-here' } $false '^0 found'
$watch = [Diagnostics.Stopwatch]::StartNew()
$r = Call 'find_text' @{ text = 'zzz-nothing-here'; timeout = 3 }
Add-Row 'ocr' 'find_text waits for its timeout' ($r.Text -match '^0 found' -and $watch.ElapsedMilliseconds -ge 3000 -and $watch.ElapsedMilliseconds -lt 6000) $watch.ElapsedMilliseconds $r.Text
Check 'ocr' 'click_text absent' 'click_text' @{ text = 'zzz-nothing-here' } $true 'not on the screen'
Check 'ocr' 'text required' 'find_text' @{} $true 'missing argument'
Check 'ocr' 'bad instance' 'find_text' @{ text = 'a'; instance = -1 } $true 'instance'
Check 'ocr' 'bad region' 'screen_text' @{ region = 'zz' } $true
Check 'ocr' 'region 1x1' 'screen_text' @{ region = '0,0,1,1' } $false 'lines=0'
$times = @(foreach ($i in 1..10) { (Call 'screen_text').Ms }) | Sort-Object
Add-Row 'ocr' 'screen_text, median of 10' ($times[5] -lt 3000) $times[5] "min=$($times[0]) max=$($times[9])"
Invoke-Adb 'am force-stop com.android.settings; input keyevent HOME; sleep 1' | Out-Null

# rotation: uinput takes portrait coordinates, the tools take the current orientation
$auto = Invoke-Adb 'settings get system accelerometer_rotation'
$user = Invoke-Adb 'settings get system user_rotation'
foreach ($turn in 1, 3) {
    Invoke-Adb "settings put system accelerometer_rotation 0; settings put system user_rotation $turn; am force-stop com.android.settings; am start -a android.settings.SETTINGS; sleep 3" | Out-Null
    $info = (Call 'device_info').Text
    $before = (Call 'dump_hierarchy').Text
    $row = [regex]::Match($before, 'TextView "(Network[^"]*|Connections|Display|Apps|Sound[^"]*|Notifications|Battery)" id=title bounds=\S+ tap=(\d+),(\d+)')
    if ($info -match "orientation=$($turn * 90)" -and $row.Success) {
        $r = Call 'click_element' @{ text = $row.Groups[1].Value; resourceId = 'title' }
        Start-Sleep -Seconds 2
        $after = (Call 'dump_hierarchy').Text
        Add-Row 'v2' "rotation $($turn * 90): click opens $($row.Groups[1].Value)" (-not $r.Error -and $after -ne $before -and $r.Text -match 'via uinput') $r.Ms $r.Text
    } else { Add-Row 'v2' "rotation $($turn * 90)" $false 0 "info=[$info] row=$($row.Success)" }
    Call 'press' @{ key = 'BACK' } | Out-Null
}
Invoke-Adb "settings put system user_rotation $user; settings put system accelerometer_rotation $auto; am force-stop com.android.settings; input keyevent HOME; sleep 1" | Out-Null
$mcp.StandardInput.Close()
Add-Row 'v2' 'session ends cleanly' ($mcp.WaitForExit(10000)) 0 "exit=$($mcp.ExitCode)"
Start-Sleep -Seconds 1
$left = Invoke-Adb 'dumpsys input | grep -c tigr-touch; ps -A | grep -c "[u]input.Uinput\|tigr-agent"'
Add-Row 'v2' 'virtual device and processes gone' (($left -split "\r?\n")[0] -eq '0') 0 "devices/processes=$($left -replace '\s+', '/')"

# the fallback backend
$mcp = Start-Tool $cli @('run', '-s', $Serial, '--backend', 'input')
$mcpErr = $mcp.StandardError.ReadToEndAsync()
Check 'fallback' 'device_info says input' 'device_info' @{} $false 'touch=input'
Invoke-Adb 'input keyevent HOME; sleep 1' | Out-Null
Check 'fallback' 'click' 'click' @{ x = 540; y = 280 } $false 'via input'
Check 'fallback' 'double_click' 'double_click' @{ x = 540; y = 1900 } $false 'via input'
Check 'fallback' 'swipe' 'swipe' @{ fx = 540; fy = 1800; tx = 540; ty = 1200 } $false 'via input'
Check 'fallback' 'drag' 'drag' @{ sx = 540; sy = 1800; ex = 540; ey = 1500 } $false 'via input'
Check 'fallback' 'pinch needs uinput' 'pinch' @{ from = 100; to = 400 } $true 'needs uinput'
$mcp.StandardInput.Close()
$mcp.WaitForExit(10000) | Out-Null
Invoke-Adb 'input keyevent HOME' | Out-Null

# ---- command line ----
function Test-Cli($name, [string[]]$arguments, $code, $want) {
    $watch = [Diagnostics.Stopwatch]::StartNew()
    $r = Invoke-Tool $cli $arguments
    $all = $r.Out + $r.Err -replace '(?m)^.*pushed.*$', ''
    Add-Row 'cli' $name ($r.Code -eq $code -and $all -match $want) $watch.ElapsedMilliseconds "exit=$($r.Code) $all"
}
$png = Join-Path $root 'work\matrix-shot.png'
Test-Cli 'info' @('info', '-s', $Serial) 0 'model='
Test-Cli 'shot' @('shot', '-s', $Serial, '-o', $png, '--region', '0,0,100,100') 0 '.*'
Add-Row 'cli' 'shot file is 100x100' ((Test-Path $png) -and (Get-PngSize ([IO.File]::ReadAllBytes($png))) -eq '100x100') 0 $png
Test-Cli 'dump' @('dump', '-s', $Serial, '--region', '0,0,100%,50%', '--mode', 'center') 0 'region='
Test-Cli 'call with spaces in JSON' @('call', '-s', $Serial, 'ui_dump', '{"contains": "no such text"}') 0 'screen='
Test-Cli 'call unknown tool' @('call', '-s', $Serial, 'nosuch') 1 'unknown tool'
Test-Cli 'call bad JSON' @('call', '-s', $Serial, 'tap', '{oops') 1 'JSON'
Test-Cli 'no serial' @('info') 2 'usage'
Test-Cli 'unknown command' @('zzz', '-s', $Serial) 2 'usage'
Test-Cli 'wrong serial' @('info', '-s', 'NOPE123') 1 'push failed|not found'
Test-Cli 'bad port' @('start', '-s', $Serial, '--port', '80') 1 '--port'

# ---- HTTP ----
$port = 8790
$start = Invoke-Tool $cli @('start', '-s', $Serial, '--port', "$port")
Add-Row 'http' 'start' ($start.Code -eq 0) 0 $start.Err
if ($start.Code -eq 0) {
    $token = [regex]::Match($start.Out, 'token=([0-9a-f]+)').Groups[1].Value
    Add-Row 'http' 'token is 48 hex' ($token.Length -eq 48) 0 "length=$($token.Length)"

    function Http($method, $path, $auth, $body) {
        $request = [Net.HttpWebRequest]::Create("http://127.0.0.1:$port$path")
        $request.Method = $method
        $request.Timeout = 60000
        $request.ServicePoint.Expect100Continue = $false
        if ($auth) { $request.Headers.Add('Authorization', "Bearer $auth") }
        try {
            if ($body) {
                $bytes = $utf8.GetBytes($body)
                $request.ContentType = 'application/json'
                $request.ContentLength = $bytes.Length
                $stream = $request.GetRequestStream(); $stream.Write($bytes, 0, $bytes.Length); $stream.Close()
            }
            $response = $request.GetResponse()
        } catch {
            $inner = $_.Exception.InnerException
            if ($null -eq $inner -or $null -eq $inner.Response) { return [pscustomobject]@{ Code = 0; Body = "$_" } }
            $response = $inner.Response
        }
        $reader = New-Object IO.StreamReader($response.GetResponseStream(), $utf8)
        $text = $reader.ReadToEnd(); $reader.Close()
        return [pscustomobject]@{ Code = [int]$response.StatusCode; Body = $text }
    }
    function Test-Http($name, $method, $path, $auth, $body, $code, $want = '.*') {
        $watch = [Diagnostics.Stopwatch]::StartNew()
        $r = Http $method $path $auth $body
        Add-Row 'http' $name ($r.Code -eq $code -and $r.Body -match $want) $watch.ElapsedMilliseconds "status=$($r.Code) bytes=$($r.Body.Length) $($r.Body)"
    }
    $ping = '{"jsonrpc":"2.0","id":1,"method":"ping"}'
    Test-Http 'no token 401' 'POST' '/mcp' '' $ping 401
    Test-Http 'wrong token 401' 'POST' '/mcp' ('0' * 48) $ping 401
    Test-Http 'token prefix 401' 'POST' '/mcp' $token.Substring(0, 47) $ping 401
    Test-Http 'ping' 'POST' '/mcp' $token $ping 200 '"result"'
    Test-Http 'notification 202' 'POST' '/mcp' $token '{"jsonrpc":"2.0","method":"notifications/initialized"}' 202
    Test-Http 'GET 405' 'GET' '/mcp' $token $null 405
    Test-Http 'other path 404' 'POST' '/other' $token $ping 404
    Test-Http 'full screenshot' 'POST' '/mcp' $token '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"screenshot","arguments":{}}}' 200 '"data"'
    Test-Http '200 KB request body' 'POST' '/mcp' $token ('{"jsonrpc":"2.0","id":3,"method":"ping","params":{"pad":"' + ('a' * 200000) + '"}}') 200 '"result"'
    $watch = [Diagnostics.Stopwatch]::StartNew()
    $r = Http 'POST' '/mcp' $token ('{"jsonrpc":"2.0","id":4,"method":"ping","params":{"pad":"' + ('a' * 20000) + '"}}')
    Add-Row 'http' '20 KB request under 1 s' ($r.Code -eq 200 -and $watch.ElapsedMilliseconds -lt 1000) $watch.ElapsedMilliseconds "status=$($r.Code)"
    $watch = [Diagnostics.Stopwatch]::StartNew()
    $r = Http 'POST' '/mcp' $token ('{"jsonrpc":"2.0","id":5,"method":"ping","params":{"pad":"' + ('a' * 100000) + '"}}')
    Add-Row 'http' '100 KB request under 2 s' ($r.Code -eq 200 -and $watch.ElapsedMilliseconds -lt 2000) $watch.ElapsedMilliseconds "status=$($r.Code)"
    $good = 0
    $watch = [Diagnostics.Stopwatch]::StartNew()
    foreach ($i in 1..50) { if ((Http 'POST' '/mcp' $token $ping).Code -eq 200) { $good++ } }
    Add-Row 'http' '50 pings in a row' ($good -eq 50) $watch.ElapsedMilliseconds "$good/50"
    $listen = Invoke-Adb "ss -ltn | grep :$port"
    Add-Row 'http' 'listens on loopback only' ($listen -match '127\.0\.0\.1' -and $listen -notmatch '0\.0\.0\.0:8790') 0 $listen
    Test-Http 'touch over HTTP' 'POST' '/mcp' $token '{"jsonrpc":"2.0","id":9,"method":"tools/call","params":{"name":"click","arguments":{"x":540,"y":1900}}}' 200 'via uinput'
    $again = Invoke-Tool $cli @('start', '-s', $Serial, '--port', "$port")
    Add-Row 'http' 'start twice restarts' ($again.Code -eq 0) 0 "exit=$($again.Code) $($again.Err)"
    $stop = Invoke-Tool $cli @('stop', '-s', $Serial)
    Start-Sleep 1
    Add-Row 'http' 'stop' ($stop.Code -eq 0 -and (Http 'POST' '/mcp' $token $ping).Code -ne 200) 0 $stop.Out
    Invoke-Tool $adb @('-s', $Serial, 'forward', '--remove', "tcp:$port") | Out-Null
    Add-Row 'http' 'stop removes the virtual device' ((Invoke-Adb 'sleep 1; dumpsys input | grep -c tigr-touch') -eq '0') 0 ''

    # --wifi: only meaningful when the PC can reach the phone over the network.
    $ip = [regex]::Match((Invoke-Adb 'ip -4 addr show wlan0'), 'inet (\d+\.\d+\.\d+\.\d+)').Groups[1].Value
    if ($ip -and (Test-Connection -ComputerName $ip -Count 1 -Quiet)) {
        $wifi = Invoke-Tool $cli @('start', '-s', $Serial, '--port', "$port", '--wifi')
        $token = [regex]::Match($wifi.Out, 'token=([0-9a-f]+)').Groups[1].Value
        $hostName = '127.0.0.1'
        function Wifi($auth, $body = '{"jsonrpc":"2.0","id":1,"method":"ping"}') {
            try {
                $request = [Net.HttpWebRequest]::Create("http://${ip}:$port/mcp"); $request.Method = 'POST'; $request.Timeout = 15000
                $request.Proxy = $null; $request.ServicePoint.Expect100Continue = $false
                $request.Headers.Add('Authorization', "Bearer $auth")
                $bytes = $utf8.GetBytes($body); $request.ContentLength = $bytes.Length
                $stream = $request.GetRequestStream(); $stream.Write($bytes, 0, $bytes.Length); $stream.Close()
                $response = $request.GetResponse()
                $reader = New-Object IO.StreamReader($response.GetResponseStream(), $utf8)
                $script:wifiBody = $reader.ReadToEnd(); $reader.Close()
                return [int]$response.StatusCode
            } catch { $inner = $_.Exception.InnerException; if ($inner -and $inner.Response) { return [int]$inner.Response.StatusCode }; return 0 }
        }
        $watch = [Diagnostics.Stopwatch]::StartNew()
        $code = Wifi $token
        Add-Row 'http' 'wifi: ping over the network' ($code -eq 200) $watch.ElapsedMilliseconds "status=$code"
        Add-Row 'http' 'wifi: wrong token 401' ((Wifi ('0' * 48)) -eq 401) 0 ''
        $times = @(foreach ($i in 1..50) { $t = [Diagnostics.Stopwatch]::StartNew(); if ((Wifi $token) -eq 200) { $t.Elapsed.TotalMilliseconds } })
        $sorted = @($times | Sort-Object)
        Add-Row 'http' 'wifi: 50 pings' ($sorted.Count -eq 50) ([int]$sorted[24]) "$($sorted.Count)/50, median ms in this column"
        $watch = [Diagnostics.Stopwatch]::StartNew()
        $code = Wifi $token '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"screenshot","arguments":{}}}'
        Add-Row 'http' 'wifi: full screenshot' ($code -eq 200 -and $script:wifiBody -match '"data":"iVBOR') $watch.ElapsedMilliseconds "bytes=$($script:wifiBody.Length)"
        $null = Wifi $token '{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"click","arguments":{"x":540,"y":1900}}}'
        $watch = [Diagnostics.Stopwatch]::StartNew()
        $code = Wifi $token '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"click","arguments":{"x":540,"y":1900}}}'
        Add-Row 'http' 'wifi: click (device already up)' ($code -eq 200 -and $script:wifiBody -match 'via uinput') $watch.ElapsedMilliseconds $script:wifiBody
        Invoke-Tool $cli @('stop', '-s', $Serial) | Out-Null
        Start-Sleep 1
        Add-Row 'http' 'wifi: closed after stop' ((Wifi $token) -eq 0) 0 ''
    } else { Write-Host 'note: PC cannot reach the phone over Wi-Fi, --wifi cases skipped' }
    Invoke-Adb 'rm -f /data/local/tmp/tigr-token' | Out-Null}

# ---- 32-bit agent ----
Invoke-Adb 'chmod 755 /data/local/tmp/tigr-agent-armv7' | Out-Null
$r = Invoke-Adb '/data/local/tmp/tigr-agent-armv7 info'
Add-Row 'armv7' 'info' ($r -match 'screen=\d+x\d+') 0 $r
$r = Invoke-Adb '/data/local/tmp/tigr-agent-armv7 call find_image ''{"name":"matrix_a"}'''
Add-Row 'armv7' 'find_image' ($r -match 'score|not found|no match') 0 $r
$r = Invoke-Adb '/data/local/tmp/tigr-agent-armv7 dump --region 0,0,100%,20%'
Add-Row 'armv7' 'dump' ($r -match 'screen=') 0 $r

# ---- cleanup and report ----
Invoke-Adb 'rm -rf /data/local/tmp/tigr-templates/matrix_* /data/local/tmp/tigr-inj /data/local/tmp/tigr-shot.png; rm -f /data/local/tmp/tigr-*.xml /data/local/tmp/tigr-*.raw /data/local/tmp/tigr-*.prop' | Out-Null
$left = Invoke-Adb 'ls /data/local/tmp/ | grep tigr'
Add-Row 'cleanup' 'files left on phone' ($left -notmatch '\.(raw|xml|prop|png)') 0 $left

$failed = @($script:rows | Where-Object { -not $_.Ok })
$lines = @("# Device test matrix", '', "Device: $Serial. Total $($script:rows.Count), failed $($failed.Count).", '', '| Group | Case | Result | ms | Note |', '|---|---|---|---|---|')
foreach ($row in $script:rows) {
    $mark = 'FAIL'; if ($row.Ok) { $mark = 'pass' }
    $lines += "| $($row.Group) | $($row.Name) | $mark | $($row.Ms) | $($row.Note) |"
}
[IO.File]::WriteAllLines($report, [string[]]$lines, $utf8)
Write-Host "TOTAL $($script:rows.Count) FAILED $($failed.Count) -> $report"
