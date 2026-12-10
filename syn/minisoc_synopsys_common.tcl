set project_root $::env(MINISOC_PROJECT_ROOT)
set cell_db $::env(MINISOC_CELL_DB)
set top minisoc_top
set rtl_files {}
foreach file [split $::env(MINISOC_RTL_FILES) \n] {
    lappend rtl_files [file join $project_root $file]
}
foreach file [linsert $rtl_files 0 $cell_db] {
    if {![file readable $file]} { error "Missing or unreadable input: $file" }
}
