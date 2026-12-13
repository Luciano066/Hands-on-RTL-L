set project_root $::env(MINISOC_PROJECT_ROOT)
set cell_db $::env(MINISOC_CELL_DB)
# D-CP-VT: every cell library (RVT first, then LVT when enabled).
set lvt_db [expr {[info exists ::env(MINISOC_CELL_DB_LVT)] ? $::env(MINISOC_CELL_DB_LVT) : ""}]
set cell_dbs [list $cell_db]
if {$lvt_db ne ""} { lappend cell_dbs $lvt_db }
set top minisoc_top
set rtl_files {}
foreach file [split $::env(MINISOC_RTL_FILES) \n] {
    lappend rtl_files [file join $project_root $file]
}
# D-CP5: synthesis and equivalence use the library ICG view of the RAM clock
# gate; simulation keeps the behavioral latch model.
set gate_model [file join $project_root rtl minisoc_mem minisoc_clock_gate.sv]
set gate_index [lsearch -exact $rtl_files $gate_model]
if {$gate_index < 0} { error "RAM clock gate model is missing from the RTL list" }
set rtl_files [lreplace $rtl_files $gate_index $gate_index [file join $project_root syn minisoc_clock_gate_icg.sv]]
foreach file [concat $cell_dbs $rtl_files] {
    if {![file readable $file]} { error "Missing or unreadable input: $file" }
}
