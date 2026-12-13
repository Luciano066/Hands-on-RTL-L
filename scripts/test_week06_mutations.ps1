# Deliberately break one property at a time in build/. A compile error
# does not count as detection: each mutant must reach its named assertion.
$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot 'activate_tools.ps1')

function Test-Mutation($Name, $Source, $Bench, $Before, $After, $Expected, [string[]]$Dependencies = @()) {
    $stem = "build/w06_mutations/$Name"
    $rtl = Get-Content -Raw -LiteralPath $Source
    $matches = [regex]::Matches($rtl, [regex]::Escape($Before))
    if ($matches.Count -ne 1) { throw "Expected one mutation site in $Source for $Name" }
    $mutant = "$stem.sv"
    Set-Content -LiteralPath $mutant -Value $rtl.Replace($Before, $After) -Encoding ASCII
    & iverilog -g2012 -Wall -s $Bench -o "$stem.vvp" @Dependencies $mutant "tb/$Bench.sv"
    if ($LASTEXITCODE -ne 0) { throw "Mutant $Name did not compile" }
    & vvp "$stem.vvp" | Set-Content -LiteralPath "$stem.log" -Encoding ASCII
    $simulationExit = $LASTEXITCODE
    $fatal = Select-String -LiteralPath "$stem.log" -Pattern '^FATAL:' | Select-Object -First 1
    if ($simulationExit -eq 0 -or !$fatal -or !$fatal.Line.Contains($Expected)) {
        Get-Content -LiteralPath "$stem.log"
        throw "Mutant $Name did not reach its expected assertion"
    }
    Write-Output "Detected $Name - $Expected"
}

Push-Location $projectRoot
try {
    New-Item -ItemType Directory -Force build/w06_mutations | Out-Null
    $memory = 'rtl/minisoc_mem/minisoc_memory.sv'
    $owner = 'rtl/minisoc_mem/minisoc_mem_owner.sv'
    $pll = 'rtl/minisoc_pll/minisoc_pll_mock.sv'
    $engine = 'rtl/minisoc_aes/minisoc_aes_top.sv'
    $engineDeps = @('rtl/minisoc_aes/aes_transforms_pkg.sv', 'rtl/minisoc_aes/minisoc_aes_dp.sv',
                    'rtl/minisoc_aes/minisoc_aes_key_exp.sv', 'rtl/minisoc_aes/minisoc_aes_core_ctrl.sv',
                    'rtl/minisoc_aes/minisoc_aes_core.sv', 'rtl/minisoc_aes/minisoc_aes_engine_ctrl.sv')
    Test-Mutation 'ram-read-on-write' $memory minisoc_memory_tb `
        'if (wr_en_i) words_q[addr_i] <= data_i;' `
        'if (wr_en_i) begin words_q[addr_i] <= data_i; data_o <= words_q[addr_i]; end' `
        'RAM WRITE changed read output'
    Test-Mutation 'skip-close-ack' $owner minisoc_mem_owner_tb `
        'CLOSE_MEM: if (!mem_ack_sync_q[1]) begin' 'CLOSE_MEM: begin' 'RAM gates overlap' `
        @('rtl/minisoc_spi/minisoc_reset_sync.sv', 'rtl/minisoc_mem/minisoc_clock_gate.sv', $memory)
    Test-Mutation 'pll-bypass-glitch' $pll minisoc_pll_mock_tb `
        'if (!clk) passthrough_open = ' 'passthrough_open = ' 'truncated or extended high pulse'
    Test-Mutation 'ctr-concatenation' $engine minisoc_aes_top_tb `
        "chaining_q ^ {64'd0, counter_q}" '{chaining_q[127:64], counter_q}' 'in-place write data' $engineDeps
    Test-Mutation 'cbc-decrypt-feedback' $engine minisoc_aes_top_tb `
        'decrypt_q ? input_block_q : core_data_o' 'core_data_o' 'in-place write data' $engineDeps
    Test-Mutation 'count-truncated' $engine minisoc_aes_top_tb `
        "requested_blocks >= 32'd1 && requested_blocks <= 32'd256" `
        "requested_blocks[8:0] >= 9'd1 && requested_blocks[8:0] <= 9'd256" `
        'single terminal error for invalid configuration' $engineDeps
    Test-Mutation 'ignore-status-ready' $engine minisoc_aes_top_tb `
        'REPORT_STATUS: if (status_ready_i)' "REPORT_STATUS: if (1'b1)" `
        'snapshot retained under backpressure' $engineDeps
    Write-Output 'MUTATION TEST PASS: 7 deliberate faults detected'
} finally { Pop-Location }
