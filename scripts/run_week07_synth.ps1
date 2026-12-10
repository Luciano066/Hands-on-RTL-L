$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot 'activate_tools.ps1')
Push-Location $projectRoot
try {
    New-Item -ItemType Directory -Force reports/synthesis/semana_07 | Out-Null
    & yosys -m slang -Q -T -l reports/synthesis/semana_07/synthesis.log -s scripts/synth_week07.ys
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
} finally { Pop-Location }
exit 0
