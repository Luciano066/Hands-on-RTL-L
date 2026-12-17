#!/usr/bin/env bash
set -uo pipefail

# Resumo de uma rodada de sintese, STA e equivalencia, lado a lado com o
# baseline entregue na Semana 8. Le apenas os relatorios; nao roda ferramenta.
# Uso: bash scripts/timing_summary.sh SYNTH_DIR
#   SYNTH_DIR: pasta criada por "make synth-synopsys" (com minisoc_top.v).
#   Usa o sta.* e o equiv.* mais recentes dentro dela. Para as familias e a
#   tabela por grupo, rode o STA com MINISOC_PT_EXTRA=syn/pt_w08_reports.tcl
#   (caminho relativo a raiz do projeto ou absoluto).
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck source=rodada.sh
source "$root/scripts/rodada.sh"
dir=${1:-}
[[ -n $dir ]] || { dir=$(ultima_rodada); [[ -n $dir ]] && printf 'SYNTH_DIR (automatico): %s\n' "$dir" >&2; }
[[ -n $dir && -f $dir/minisoc_top.v ]] || { echo 'Uso: bash scripts/timing_summary.sh SYNTH_DIR (pasta com minisoc_top.v)' >&2; exit 2; }
dir=$(cd "$dir" && pwd)
sta=$(ls -1dt "$dir"/sta.* 2>/dev/null | head -n 1)
equiv=$(ls -1dt "$dir"/equiv.* 2>/dev/null | head -n 1)
titulo() { printf '\n=== %s ===\n' "$1"; }

titulo "Sintese (DC): $dir"
log=$dir/synthesis.log
if [[ -f $log ]]; then
  printf 'Erros no log: %s   Latches: %s\n' "$(grep -c '^Error' "$log")" \
    "$(grep -cE '\|[[:space:]]*Latch[[:space:]]*\|' "$log")"
  grep -E '^(GATE_EXCEPTIONS|AES_MULTICYCLE|PRECOMPUTE_MULTICYCLE|OPERAND_MULTICYCLE|MULTI_VT|RAM_CLOCK_ICG|CLK_MARGIN|SYS_TARGET|REG_MERGE|ECO_SOURCE|ECO_APPLIED)' "$log"
fi
grep -m 1 'Number of cells' "$dir/reports/area.rpt" 2>/dev/null
grep -m 1 'Total cell area' "$dir/reports/area.rpt" 2>/dev/null
echo 'Baseline W08: 27943 celulas, area 84482.04'
awk '$1 == "minisoc_top" && NF >= 6 && $2 ~ /e[+-]/ {
  printf "Potencia total: %.2f mW (baseline W08: 68.7 mW)\n", $5/1e3 }' "$dir/reports/power.rpt" 2>/dev/null
if [[ -f $dir/reports/qor.rpt ]]; then
  echo 'Pior folga por grupo no DC (inclui a margem de 50 ps do clk e do sys_clk; sys_clk no divisor de SYS_TARGET):'
  awk '/Timing Path Group/ { g = $4 } /Critical Path Slack:/ { printf "  %-22s %s\n", g, $4 }' "$dir/reports/qor.rpt"
fi

titulo "PrimeTime: ${sta:-sem sta.* em $dir}"
if [[ -n $sta ]]; then
  printf '%-10s %8s %8s %8s %8s %8s %8s %8s %6s %5s %5s\n' cenario clk sys_clk mem_clk spi_sclk reset ram_pin hold viol cap tran
  for d in "$sta"/div*; do
    c=${d##*/}
    if [[ -f $d/wns.rpt ]]; then
      linha=$(awk '
        $1 == "WNS" && $2 == "max" { v[$3] = sprintf("%+.3f", $4) }
        $1 == "WNS" && $2 == "min" { if (h == "" || $4 < h) h = $4 }
        END { printf "%8s %8s %8s %8s %8s %8s %+8.3f", v["clk"], v["sys_clk"], v["mem_clk"],
              v["spi_sclk"], v["**async_default**"], v["**default**"], h }' "$d/wns.rpt")
    else
      linha='(sem wns.rpt: rode com MINISOC_PT_EXTRA)'
    fi
    viol=$(awk '$1 == "NUM" { print $2; exit }' "$d/global_setup.rpt" 2>/dev/null)
    # DRC do PT (item 3): violacoes de max_capacitance e max_transition.
    drc=$(awk '/^[[:space:]]*(max_capacitance|max_transition)[[:space:]]*$/ { s = $1; next }
               /^[[:space:]]*(max_delay|min_delay|recovery|removal|min_period|min_pulse_width|clock_gating|max_fanout|min_capacitance|min_transition)/ { s = ""; next }
               /VIOLATED/ && s != "" { n[s]++ }
               END { printf "%5d %5d", n["max_capacitance"], n["max_transition"] }' "$d/violations.rpt" 2>/dev/null)
    printf '%-10s %s %6s %s\n' "$c" "$linha" "${viol:-0}" "$drc"
  done
  echo 'Baseline W08 sys_clk: /1 -1.362, /2 -0.862, /4 e /8 +0.068; reset /1 -0.335, demais +0.102;'
  echo '                      clk +0.040; hold +0.057; violacoes /1 2900, /2 895 (AES) e 893 (MEM).'
  for c in div1_AES div2_AES; do
    f=$sta/$c/familias.rpt
    [[ -f $f ]] || continue
    printf '\nFamilias em %s (pior caminho; slack inicio -> fim):\n' "$c"
    awk '/^### FAMILIA/ { f = $3 } /Startpoint:/ { sp = $2 } /Endpoint:/ { ep = $2 }
         /slack \(/ { printf "  %-16s %8s  %s -> %s\n", f, $NF, sp, ep }' "$f"
  done
  printf '\nCruzamentos de clock em div1_AES:\n'
  grep -h '^CDC ' "$sta/div1_AES/timing.log" 2>/dev/null | cut -c1-150
  printf '\nErros nos logs do PT: %s\n' "$(cat "$sta"/div*/timing.log 2>/dev/null | grep -c '^Error')"
fi

titulo "Formality: ${equiv:-sem equiv.* em $dir}"
if [[ -n $equiv && -f $equiv/equivalence.log ]]; then
  grep -E 'Verification (SUCCEEDED|FAILED|INCONCLUSIVE)|Passing|Failing|Aborted|Unverified' "$equiv/equivalence.log" | tail -n 6
  echo 'Baseline W08: SUCCEEDED, 4425 pontos'
fi
