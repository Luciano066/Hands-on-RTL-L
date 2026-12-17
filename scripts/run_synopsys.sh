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

# shellcheck source=rodada.sh
source "$root/scripts/rodada.sh"

# $1: the folder given by the user. Empty picks the latest run (the latest
# synthesis for "eco", else its latest eco.* when there is one); the word
# "sintese" picks the latest synthesis itself.
synthesis_dir() {
  local dir=$1
  [[ $dir == sintese ]] && set -- "" synth && dir=
  if [[ -z $dir ]]; then
    if [[ ${2:-} == synth ]]; then dir=$(ultima_sintese); else dir=$(ultima_rodada); fi
    [[ -n $dir ]] && printf 'SYNTH_DIR (automatico): %s\n' "$dir" >&2
  fi
  [[ -n "$dir" && -f "$dir/minisoc_top.v" ]] || {
    echo 'Nenhuma sintese encontrada: rode make sintese ou passe SYNTH_DIR.' >&2
    return 2
  }
  (cd "$dir" && pwd)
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
    # PrimeTime runs inside each scenario folder: a relative extra report
    # path is taken from the project root, and it must exist.
    if [[ -n ${MINISOC_PT_EXTRA:-} ]]; then
      [[ $MINISOC_PT_EXTRA == /* ]] || MINISOC_PT_EXTRA=$root/$MINISOC_PT_EXTRA
      [[ -f $MINISOC_PT_EXTRA ]] || { printf 'Missing extra report: %s\n' "$MINISOC_PT_EXTRA" >&2; exit 2; }
      export MINISOC_PT_EXTRA
    fi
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
  eco)
    # D-CP-ECO: PrimeTime fixes its DRC violations, then the setup paths
    # under the DC margin (D-CP-R11), in one scenario (/1, AES owner by
    # default) and DC applies the changes. The eco.* folder holds
    # the ECO netlist, DDC, SVF and reports: pass it as SYNTH_DIR to sta,
    # equiv and timing-summary.
    MINISOC_SYNTH_DIR=$(synthesis_dir "${2:-}" synth)
    export MINISOC_SYNTH_DIR
    [[ -s "$MINISOC_SYNTH_DIR/minisoc_top.ddc" && -s "$MINISOC_SYNTH_DIR/minisoc_top.svf" ]] || {
      echo 'Missing synthesis DDC or SVF.' >&2; exit 2; }
    run_dir=$(mktemp -d "$MINISOC_SYNTH_DIR/eco.XXXXXXXX")
    printf 'ECO: %s\n' "$run_dir"
    mkdir "$run_dir/pt"
    (
      cd "$run_dir/pt"
      # D-CP-R10: the ECO loads /1 with the AES owner, the tightest sys_clk,
      # so its buffers cannot spend the slack of /1 unseen.
      export MINISOC_PLL_DIV=${MINISOC_ECO_DIV:-1} MINISOC_RAM_OWNER=${MINISOC_ECO_OWNER:-AES}
      run_tool pt_shell pt_eco_drc.tcl MINISOC_PT_ECO_DONE eco.log
    )
    grep -E '^ECO_' "$run_dir/pt/eco.log"
    cp "$MINISOC_SYNTH_DIR/minisoc_top.svf" "$run_dir/"
    export MINISOC_ECO_CHANGES=$run_dir/pt/eco_changes.tcl
    cd "$run_dir"
    run_tool dc_shell dc_apply_eco.tcl MINISOC_DC_ECO_DONE synthesis.log
    grep -E '^ECO_APPLIED' synthesis.log
    printf 'ECO netlist: %s/minisoc_top.v\n' "$run_dir"
    ;;
  equiv)
    MINISOC_SYNTH_DIR=$(synthesis_dir "${2:-}")
    export MINISOC_SYNTH_DIR
    [[ -s "$MINISOC_SYNTH_DIR/minisoc_top.svf" ]] || { echo 'Missing synthesis guidance (SVF).' >&2; exit 2; }
    run_dir=$(mktemp -d "$MINISOC_SYNTH_DIR/equiv.XXXXXXXX")
    printf 'Formality: %s\n' "$run_dir"
    cd "$run_dir"
    run_tool fm_shell fm_minisoc_top.tcl MINISOC_FM_PASS equivalence.log
    printf 'Resumo: make resumo-equiv EQUIV_DIR=%s\n' "$run_dir"
    ;;
  equiv-diag)
    # W09 diagnostic exercise: one intentional change, in a copy of the RTL
    # (rtl) or of the netlist (netlist). Formality must report it as failing
    # points; the run fails only if verification passes.
    MINISOC_SYNTH_DIR=$(synthesis_dir "${2:-}")
    export MINISOC_SYNTH_DIR
    kind=${3:-}
    [[ $kind == rtl || $kind == netlist ]] || { echo 'Usage: equiv-diag SYNTH_DIR rtl|netlist' >&2; exit 2; }
    [[ -s "$MINISOC_SYNTH_DIR/minisoc_top.svf" ]] || { echo 'Missing synthesis guidance (SVF).' >&2; exit 2; }
    run_dir=$(mktemp -d "$MINISOC_SYNTH_DIR/diag_$kind.XXXXXXXX")
    printf 'Formality (diagnostic, %s): %s\n' "$kind" "$run_dir"
    if [[ $kind == rtl ]]; then
      # One entry of the forward S-box (SubBytes and SubWord): S(00) = 62
      # instead of 63, a one-bit error.
      original=$root/rtl/minisoc_aes/aes_transforms_pkg.sv
      copy=$run_dir/aes_transforms_pkg.sv
      sed "s/8'h00: aes_sbox = 8'h63;/8'h00: aes_sbox = 8'h62;/" "$original" > "$copy"
      cmp -s "$original" "$copy" && { echo 'The RTL change was not applied.' >&2; exit 1; }
      export MINISOC_FM_RTL_SWAP="$original $copy"
      printf "Diagnostic change (RTL): aes_sbox(8'h00) = 8'h62 instead of 8'h63\n" | tee "$run_dir/mutacao.txt"
    else
      # The first two-input AND or OR cell of minisoc_ctrl swaps function
      # (AND2 <-> OR2: same pins, drive and threshold voltage).
      copy=$run_dir/minisoc_top.v
      awk -v target=minisoc_ctrl -v note="$run_dir/mutacao.txt" '
        /^module / { mod = $2; sub(/\(.*/, "", mod) }
        !done && mod == target && /^[ \t]*(AND|OR)2X[0-9]+_(RVT|LVT)[ \t]/ {
          cell = $1
          swapped = (cell ~ /^AND/) ? "OR" substr(cell, 4) : "AND" substr(cell, 3)
          sub(cell, swapped)
          printf "Diagnostic change (netlist): %s/%s %s -> %s\n", mod, $2, cell, swapped > "/dev/stderr"
          printf "Diagnostic change (netlist): %s/%s %s -> %s\n", mod, $2, cell, swapped > note
          done = 1
        }
        { print }
        END { if (!done) exit 3 }' "$MINISOC_SYNTH_DIR/minisoc_top.v" > "$copy" ||
        { echo 'No AND2/OR2 cell found in minisoc_ctrl.' >&2; exit 1; }
      export MINISOC_FM_NETLIST=$copy
    fi
    export MINISOC_FM_EXPECT_FAIL=1
    cd "$run_dir"
    run_tool fm_shell fm_minisoc_top.tcl MINISOC_FM_DIAG_DONE equivalence.log
    printf 'Resumo: make resumo-%s\n' "$kind"
    ;;
  *) printf 'Usage: bash %s synth | sta SYNTH_DIR | eco SYNTH_DIR | equiv SYNTH_DIR | equiv-diag SYNTH_DIR rtl|netlist\n' "$0" >&2; exit 2 ;;
esac
