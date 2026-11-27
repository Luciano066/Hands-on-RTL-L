param([switch]$Regression, [switch]$Synthesis)

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot 'activate_tools.ps1')
Push-Location $projectRoot
try {
    $target = if ($Regression) { 'regression' } else { 'test-week06' }
    & make -j4 $target
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    if ($Synthesis) {
        & make synth-week06
        if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    }
} finally { Pop-Location }
exit 0
