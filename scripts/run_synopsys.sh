#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
export MINISOC_PROJECT_ROOT=$root
export MINISOC_CELL_DB=${MINISOC_CELL_DB:-${MINISOC_PDK:-/Tools/PDK/SAED32/EDK_Digital}/lib/stdcell_rvt/db_nldm/saed32rvt_tt1p05v25c.db}
# D-CP-VT: second threshold library (LVT) for the critical paths. An empty
# value (MINISOC_CELL_DB_LVT=) runs the RVT-only flow of Week 8.
export MINISOC_CELL_DB_LVT=${MINISOC_CELL_DB_LVT-${MINISOC_PDK:-/Tools/PDK/SAED32/EDK_Digital}/lib/stdcell_lvt/db_nldm/saed32lvt_tt1p05v25c.db}
export MINISOC_RTL_FILES
MINISOC_RTL_FILES=$(make --no-print-directory -s -C "$root" list-minisoc-rtl)
work_base=${MINISOC_SYNOPSYS_OUT:-$root/build/synopsys/minisoc_top}

run_tool() {
  local executable=$1 recipe=$2 marker=$3 log=$4
  command -v "$executable" >/dev/null || { printf '%s is missing from PATH.\n' "$executable" >&2; return 2; }
  "$executable" -f "$root/syn/$recipe" > "$log" 2>&1 || { tail -n 32 "$log" >&2; return 1; }
  if ! grep -qx "$marker" "$log" || grep -q '^Error:' "$log"; then
    grep '^Error:' "$log" >&2 || true
    tail -n 26 "$log" >&2
    return 1
  fi
}

synthesis_dir() {
  [[ -n "$1" && -f "$1/minisoc_top.v" ]] || {
    echo 'Supply a completed synthesis directory containing minisoc_top.v.' >&2
    return 2
  }
  (cd "$1" && pwd)
}

case "${1:-}" in
  synth)
    mkdir -p "$work_base"
    run_dir=$(mktemp -d "$(cd "$work_base" && pwd)/synth.XXXXXXXX")
    printf 'Synthesis: %s\n' "$run_dir"
    cd "$run_dir"
    run_tool dc_shell dc_minisoc_top.tcl MINISOC_DC_DONE synthesis.log
    printf 'Mapped netlist: %s/minisoc_top.v\n' "$run_dir"
    ;;
  sta)
    MINISOC_SYNTH_DIR=$(synthesis_dir "${2:-}")
    export MINISOC_SYNTH_DIR
    run_dir=$(mktemp -d "$MINISOC_SYNTH_DIR/sta.XXXXXXXX")
    printf 'PrimeTime: %s\n' "$run_dir"
    failure=0
    for divisor in 1 2 4 8; do
      for owner in MEM AES; do
        case_dir=$run_dir/div${divisor}_$owner
        mkdir "$case_dir"
        if (
          cd "$case_dir"
          export MINISOC_PLL_DIV=$divisor MINISOC_RAM_OWNER=$owner
          run_tool pt_shell pt_minisoc_top.tcl MINISOC_PT_DONE timing.log
        ); then
          printf 'Scenario /%s %s: reports generated\n' "$divisor" "$owner"
        else
          failure=1
        fi
      done
    done
    exit "$failure"
    ;;
  equiv)
    MINISOC_SYNTH_DIR=$(synthesis_dir "${2:-}")
    export MINISOC_SYNTH_DIR
    [[ -s "$MINISOC_SYNTH_DIR/minisoc_top.svf" ]] || { echo 'Missing synthesis guidance (SVF).' >&2; exit 2; }
    run_dir=$(mktemp -d "$MINISOC_SYNTH_DIR/equiv.XXXXXXXX")
    printf 'Formality: %s\n' "$run_dir"
    cd "$run_dir"
    run_tool fm_shell fm_minisoc_top.tcl MINISOC_FM_PASS equivalence.log
    ;;
  *) printf 'Usage: bash %s synth | sta SYNTH_DIR | equiv SYNTH_DIR\n' "$0" >&2; exit 2 ;;
esac
