# Build tigrmcp.exe and both Android agents into work\dist.
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$dist = Join-Path $root 'work\dist'
New-Item -ItemType Directory -Force $dist | Out-Null
$json = if ($env:TIGR_JSON) { $env:TIGR_JSON } else { Join-Path (Split-Path $root -Parent) 'tigr_json' }
$paths = @('--path', $root)
foreach ($dir in @($json, (Join-Path $root 'modules\tigr_json'))) { if (Test-Path $dir) { $paths += @('--path', $dir); break } }
Push-Location $root
try {
    & daomai build cli\tigrmcp.tg -o "$dist\tigrmcp.exe" --release
    if ($LASTEXITCODE -ne 0) { exit 1 }
    foreach ($abi in 'arm64', 'armv7') {
        & daomai build agent\tigr_agent.tg -o "$dist\tigr-agent-$abi" --target=android-$abi --release @paths
        if ($LASTEXITCODE -ne 0) { exit 1 }
    }
} finally { Pop-Location }
Get-ChildItem $dist | Select-Object Name, Length
