# Core tests. The agent itself needs a phone and is not run here.
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$work = Join-Path $root 'work'
New-Item -ItemType Directory -Force $work | Out-Null
foreach ($test in Get-ChildItem $PSScriptRoot -Filter 'test_*.tg') {
    $exe = Join-Path $work ($test.BaseName + $(if ($env:OS -eq 'Windows_NT') { '.exe' } else { '' }))
    & daomai build $test.FullName -o $exe --path $root
    if ($LASTEXITCODE -ne 0) { exit 1 }
    & $exe
    if ($LASTEXITCODE -ne 0) { exit 1 }
}
exit 0
