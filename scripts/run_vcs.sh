#!/usr/bin/env bash
set -euo pipefail

# Run with Synopsys VCS on PATH.
case "${1:-}" in
  1) targets=(smoke) ;;
  2) targets=(test-aes-transforms) ;;
  3) targets=(test-aes-dp) ;;
  4) targets=(test-aes-key test-aes-core) ;;
  5) targets=(test-spi test-spi-cdc) ;;
  6) targets=(test-memory test-pll test-ownership test-aes-engine test-minisoc-top) ;;
  7) targets=(pll-phase) ;;
  top) targets=(test-minisoc-top) ;;
  regression|all)
    targets=(smoke test-aes-transforms test-aes-dp test-aes-key test-aes-core
             test-spi test-spi-cdc test-memory test-pll test-ownership
             test-aes-engine test-minisoc-top)
    if [[ $1 == all ]]; then targets+=(pll-phase); fi ;;
  *) printf 'Usage: bash %s {1|2|3|4|5|6|7|top|regression|all}\n' "$0" >&2; exit 2 ;;
esac

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
cd "$root"
[[ -f Makefile && -d rtl && -d tb ]] || { echo 'MiniSoC repository root not found.' >&2; exit 2; }
command -v vcs >/dev/null || { echo 'VCS is missing from PATH.' >&2; exit 2; }

# Resolve all sources before running, so a missing target fails before any compilation.
declare -A compile_lines
for target in "${targets[@]}"; do
  if [[ $target == pll-phase ]]; then
    phase_bench=constraints/review_week07/pll_phase_tb.sv
    [[ -f $phase_bench ]] || { printf 'Missing %s (Week 7 local files).\n' "$phase_bench" >&2; exit 2; }
    compile_lines[$target]="iverilog -g2012 -Wall -s pll_phase_tb -o build/pll_phase.vvp rtl/minisoc_pll/minisoc_pll_mock.sv $phase_bench"
    continue
  fi
  recipe=$(make --no-print-directory -n IVERILOG=iverilog "$target")
  compile_lines[$target]=$(awk '/^iverilog -g2012 -Wall -s / {print}' <<< "$recipe")
  if [[ -z ${compile_lines[$target]} || ${compile_lines[$target]} == *$'\n'* ]]; then
    printf 'Expected one Icarus compile command for %s in Makefile.\n' "$target" >&2
    exit 2
  fi
done

out_base=${MINISOC_VCS_OUT:-build/vcs}
mkdir -p "$out_base"
out_base=$(cd "$out_base" && pwd)
run_dir=$(mktemp -d "$out_base/run.XXXXXXXX")
printf 'Logs: %s\n' "$run_dir"

for target in "${targets[@]}"; do
  # Makefile format: iverilog -g2012 -Wall -s TOP -o OUTPUT SOURCES...
  read -r -a cmd <<< "${compile_lines[$target]}"
  top=${cmd[4]}
  sources=()
  for source in "${cmd[@]:7}"; do sources+=("$root/$source"); done
  test_dir=$run_dir/$target
  mkdir "$test_dir"
  ln -s "$root/tb" "$test_dir/tb"  # Preserve relative $readmemh("tb/vectors/…") paths.

  printf '\n[%s] %s\n' "$target" "$top"
  (
    cd "$test_dir"
    vcs -full64 -sverilog -top "$top" -o simv "${sources[@]}" > compile.log 2>&1 || {
      tail -n 30 compile.log >&2; exit 1;
    }
    ./simv > simulation.log 2>&1 || { tail -n 30 simulation.log >&2; exit 1; }
    if grep -Eqi '^[[:space:]]*(Error[-:]|Fatal[: -])' simulation.log; then
      tail -n 30 simulation.log >&2
      exit 1
    fi
    grep -E '^[[:upper:] ]+TEST PASS([[:space:]]*:|$)|^PASS$' simulation.log || {
      tail -n 30 simulation.log >&2; exit 1;
    }
  )
done
printf '\nPASS: %d suites\n' "${#targets[@]}"
