param([switch]$Synthesis)

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot 'activate_tools.ps1')

function Invoke-LoggedMake([string[]]$MakeArguments, [string]$LogPath) {
    & make @MakeArguments 2>&1 | ForEach-Object { "$_" } | Set-Content -Encoding UTF8 $LogPath
    $toolExit = $LASTEXITCODE
    if ($toolExit -ne 0) { Get-Content $LogPath -Tail 60; exit $toolExit }
    Select-String -Path $LogPath -Pattern 'TEST PASS|TOP LATENCY|GNU Make |Verilator 5|Icarus Verilog version|[Ww]arning|ERROR:|Found and reported [1-9]' |
        ForEach-Object { $_.Line }
}

Push-Location $projectRoot
try {
    New-Item -ItemType Directory -Force build | Out-Null
    $ErrorActionPreference = 'Continue'
    Invoke-LoggedMake @('versions') 'build/w06_versions.log'
    Invoke-LoggedMake @('clean') 'build/w06_clean.log'
    Invoke-LoggedMake @('-j4','regression') 'build/w06_regression.log'
    if ($Synthesis) {
        & yosys -V | Add-Content build/w06_versions.log
        if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
        Invoke-LoggedMake @('synth-week06','synth-spi','synth-aes') 'build/w06_synthesis.log'
        Write-Output 'Generic synthesis finished: RAM, ownership, engine, SPI/CDC and AES primitives.'
    }
} finally { Pop-Location }
exit 0
