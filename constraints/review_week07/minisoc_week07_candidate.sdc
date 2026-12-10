# Source once per linked design. Periods in ns are the v1.1 design targets.
# Review inputs: PLL_DIV, RAM_OWNER, PLL_CLK_PIN, RAM_CLK_PIN,
# MEM_GATE_PIN and AES_GATE_PIN. Pin names refer to the mapped design.
foreach var {PLL_DIV RAM_OWNER PLL_CLK_PIN RAM_CLK_PIN MEM_GATE_PIN AES_GATE_PIN} {
    if {![info exists $var] || [set $var] eq ""} {
        error "Week 07: set $var before sourcing this SDC"
    }
}
if {$PLL_DIV ni {1 2 4 8} || $RAM_OWNER ni {MEM AES}} {
    error "Week 07: expected PLL_DIV in {1 2 4 8}, RAM_OWNER in {MEM AES}"
}
if {[llength [lsort -unique [list $PLL_CLK_PIN $RAM_CLK_PIN $MEM_GATE_PIN $AES_GATE_PIN]]] != 4} {
    error "Week 07: clock and gate pins must be distinct"
}
foreach {port period} {clk 0.500 spi_sclk 40.000 mem_clk 5.000} {
    set w07_port($port) [get_ports -quiet $port]
    if {[llength $w07_port($port)] != 1} {
        error "Week 07: expected one port named $port"
    }
    set w07_period($port) $period
}
foreach var {PLL_CLK_PIN RAM_CLK_PIN MEM_GATE_PIN AES_GATE_PIN} {
    set name [set $var]
    set w07_pin($var) [get_pins -quiet $name]
    if {[llength $w07_pin($var)] != 1 || [get_full_name [lindex $w07_pin($var) 0]] ne $name} {
        error "Week 07: $var must identify one exact mapped pin ($name)"
    }
}
foreach clock {clk spi_sclk mem_clk sys_clk ram_clk} {
    if {[llength [get_clocks -quiet $clock]] != 0} {
        error "Week 07: clock $clock already exists; use a fresh timing session per scenario"
    }
}

set_cmd_units -time ns
foreach port {clk spi_sclk mem_clk} {
    set period $w07_period($port)
    # Ideal 50% waveform for review. Replace with the specified duty cycle
    # of each interface when preparing timing constraints for signoff.
    create_clock -name $port -period $period -waveform [list 0 [expr {$period / 2.0}]] $w07_port($port)
}

if {$PLL_DIV == 1} {
    # In steady state the gate passes both reference edges.
    set w07_pll_waveform {-divide_by 1}
} else {
    # OpenSTA numbers both reference edges from 1. All three selected
    # edges are falling: first rise, first fall, next rise of sys_clk.
    set w07_pll_waveform [list -edges [list 2 [expr {2 + $PLL_DIV}] [expr {2 + 2 * $PLL_DIV}]]]
}
create_generated_clock -name sys_clk -source $w07_port(clk) -master_clock clk \
    {*}$w07_pll_waveform $w07_pin(PLL_CLK_PIN)

if {$RAM_OWNER eq "MEM"} {
    set_case_analysis 1 $w07_pin(MEM_GATE_PIN)
    set_case_analysis 0 $w07_pin(AES_GATE_PIN)
    set w07_ram_source $w07_port(mem_clk)
    set w07_ram_master mem_clk
} else {
    set_case_analysis 0 $w07_pin(MEM_GATE_PIN)
    set_case_analysis 1 $w07_pin(AES_GATE_PIN)
    set w07_ram_source $w07_pin(PLL_CLK_PIN)
    set w07_ram_master sys_clk
}
create_generated_clock -name ram_clk -source $w07_ram_source -master_clock $w07_ram_master \
    -divide_by 1 $w07_pin(RAM_CLK_PIN)

puts stderr "Week 07: I/O delays, uncertainty, skew, reset budgets and physical PLL data are pending."
