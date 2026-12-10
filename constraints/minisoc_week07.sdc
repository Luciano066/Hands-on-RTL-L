# PROVISIONAL constraint template. Nanoseconds; one PLL scenario per run.
# The PLL is a black box in generic synthesis. Replace pin names with actual
# library pin names and model clock switching/gates before running STA.
# Target maxima from architecture v1.1, not measured operating frequencies.
create_clock -name clk -period 0.500 [get_ports clk]
create_clock -name spi_sclk -period 40.000 [get_ports spi_sclk]
create_clock -name mem_clk -period 5.000 [get_ports mem_clk]

# Select exactly one scenario, with PLL_DIV set to 1, 2, 4 or 8 externally.
# The generated-clock source and pin must resolve on the mapped PLL instance.
if {![info exists PLL_DIV] || [lsearch -exact {1 2 4 8} $PLL_DIV] < 0} {
    error "Set PLL_DIV to 1, 2, 4 or 8 before sourcing this template"
}
create_generated_clock -name sys_clk -source [get_ports clk] -divide_by $PLL_DIV [get_pins pll/sys_clk]

# SPI and external memory clocks are independent of reference/PLL.
# This does not waive bundled data setup/skew or CDC/RDC signoff obligations.
set_clock_groups -asynchronous -group [get_clocks spi_sclk] -group [get_clocks {clk sys_clk}] -group [get_clocks mem_clk]

# P19: ram_clk carries either mem_clk or sys_clk via a functional gate mux.
# Add case-analyzed, mode-specific propagated clocks at its mapped output;
# check both paths and each of four divisor scenarios before timing signoff.
# P14/P21/P27: input/output delays, clock uncertainty, duty cycles, reset
# recovery/removal and bundled-data max delay/skew need the actual interface
# and technology values. No placeholder delay or blanket false path is applied.
