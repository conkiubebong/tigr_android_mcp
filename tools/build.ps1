# Build tigrmcp.exe and both Android agents into work\dist.
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$dist = Join-Path $root 'work\dist'
New-Item -ItemType Directory -Force $dist | Out-Null
# tigr_ocr: an installed module, $env:TIGR_OCR, or a checkout beside this one.
$ocr = if ($env:TIGR_OCR) { $env:TIGR_OCR } else { Join-Path (Split-Path $root -Parent) 'tigr_ocr' }
$paths = @('--path', $root)
if (Test-Path (Join-Path $ocr 'tigr_ocr')) { $paths += @('--path', $ocr) }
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
