# Core tests. The agent itself needs a phone and is not run here.
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$work = Join-Path $root 'work'
New-Item -ItemType Directory -Force $work | Out-Null
$exe = Join-Path $work $(if ($env:OS -eq 'Windows_NT') { 'test_core.exe' } else { 'test_core' })
& daomai build (Join-Path $PSScriptRoot 'test_core.tg') -o $exe --path $root
if ($LASTEXITCODE -ne 0) { exit 1 }
& $exe
exit $LASTEXITCODE
