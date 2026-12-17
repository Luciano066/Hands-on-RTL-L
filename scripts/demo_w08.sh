#!/usr/bin/env bash
set -uo pipefail

# Demonstracao da Semana 8 a partir dos relatorios (sem rodar as ferramentas).
# Uso: bash scripts/demo_w08.sh [tudo|sdc|caixas|sintese|area|timing|potencia|formal|netlist] [ORIGEM]
#   ORIGEM = antes: pacote da Semana 8; depois: rodada mais recente deste clone.
#   ORIGEM: a pasta semana_08 do pacote da entrega, ou uma pasta synth.* ou
#   eco.* do fluxo Synopsys. Sem ela, usa PACOTE ou SYNTH_DIR do ambiente;
#   depois, o pacote mais recente em build/entrega_w08.*/ e, por fim, a
#   rodada mais recente em build/synopsys/minisoc_top/ deste clone.
#   A pasta build/ nao vai para o git: num clone novo, rode o fluxo
#   (make synth-synopsys etc.) ou passe a pasta de outro clone.
etapas='tudo sdc caixas sintese area timing potencia formal netlist'
etapa=${1:-tudo}
[[ " $etapas " == *" $etapa "* ]] || { echo "Uso: bash $0 [${etapas// /|}] [ORIGEM]" >&2; exit 2; }

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
pacote_w08() { ls -1dt "$root"/build/entrega_w08.*/semana_08 "$root"/../project_w07/build/entrega_w08.*/semana_08 2>/dev/null | head -n 1; }
rodada_recente() {
  local r
  r=$(ls -1dt "$root"/build/synopsys/minisoc_top/synth.*/eco.* 2>/dev/null | head -n 1)
  [[ -n $r ]] || r=$(ls -1dt "$root"/build/synopsys/minisoc_top/synth.* 2>/dev/null | head -n 1)
  printf '%s\n' "$r"
}
origem=${2:-${PACOTE:-${SYNTH_DIR:-}}}
# Atalhos: "antes" = pacote da entrega da Semana 8 (antes do plano de
# correcao); "depois" = rodada mais recente do fluxo neste clone.
case $origem in
  antes)
    origem=$(pacote_w08)
    [[ -n $origem ]] || { echo "Pacote da Semana 8 nao encontrado em $root/build/entrega_w08.*/ nem em ../project_w07/build/. Use make demo-w08-compara, que usa os numeros do relatorio." >&2; exit 2; } ;;
  depois) origem=$(rodada_recente) ;;
  '') origem=$(pacote_w08); [[ -n $origem ]] || origem=$(rodada_recente) ;;
esac
if [[ -z $origem || ! -d $origem ]]; then
  {
    echo "Nenhum relatorio encontrado${origem:+ em $origem}."
    echo "Procurei em $root/build/entrega_w08.*/semana_08 e $root/build/synopsys/minisoc_top/synth.*."
    echo 'A pasta build/ nao vem com o git clone. Opcoes:'
    echo '  make demo-w08 SYNTH_DIR=<pasta synth.* ou eco.* de uma rodada>'
    echo '  make demo-w08 PACOTE=<pasta semana_08 do pacote da entrega>'
    echo '  ou rode o fluxo neste clone: make synth-synopsys, eco-synopsys, sta-synopsys e equiv-synopsys'
  } >&2
  exit 2
fi
origem=$(cd "$origem" && pwd)
pkg=$origem

# Caminho de cada relatorio: no pacote (dc/, pt/, fm/, sdc/, netlist/) ou
# numa rodada do fluxo (reports/, sta.*, equiv.*; a pasta eco.* herda da
# sintese o SDC e o check_design).
if [[ -d $origem/dc || -f $origem/LEIAME.txt ]]; then
  modo=pacote
  f_sdc=$origem/sdc/minisoc_top_synthesis.sdc
  f_check=$origem/dc/check_design.rpt
  f_log=$origem/dc/synthesis.log
  f_area=$origem/dc/area.rpt
  f_power=$origem/dc/power.rpt
  d_pt=$origem/pt
  d_fm=$origem/fm
  f_net=$origem/netlist/minisoc_top.v
else
  modo=rodada
  acha() {
    local d
    for d in "$origem" "$(dirname "$origem")"; do
      [[ -e $d/$1 ]] && { printf '%s\n' "$d/$1"; return; }
    done
    printf '%s\n' "$origem/$1"
  }
  f_sdc=$(acha minisoc_top_synthesis.sdc)
  f_check=$(acha reports/check_design.rpt)
  f_log=$origem/synthesis.log
  f_area=$origem/reports/area.rpt
  f_power=$origem/reports/power.rpt
  d_pt=$(ls -1dt "$origem"/sta.* 2>/dev/null | head -n 1); d_pt=${d_pt:-$origem/sta}
  d_fm=$(ls -1dt "$origem"/equiv.* 2>/dev/null | head -n 1); d_fm=${d_fm:-$origem/equiv}
  f_net=$origem/minisoc_top.v
fi

titulo() { printf '\n==================================================\n %s\n==================================================\n' "$1"; }
pausa() { [[ $etapa == tudo && -t 0 ]] && read -r -p $'\n[Enter para continuar] ' _; return 0; }
mostra() { if [[ -f $1 ]]; then cat "$1"; else echo "(nao encontrado: ${1#$pkg/})"; fi; }
quer() { [[ $etapa == tudo || $etapa == "$1" ]]; }
falhou=0

titulo "Origem ($modo): $pkg"
[[ -f $pkg/LEIAME.txt ]] && grep -E '^(MiniSoC|gerado|origem|dc:|pt:|fm:)' "$pkg/LEIAME.txt"
if [[ -f $pkg/MANIFEST.sha256 ]]; then
  if (cd "$pkg" && sha256sum --quiet -c MANIFEST.sha256 > /dev/null 2>&1); then
    echo 'Integridade: MANIFEST.sha256 confere'
  else echo 'Integridade: MANIFEST.sha256 NAO confere'; falhou=1; fi
fi
pausa

if quer sdc; then
  titulo '1. SDC: clocks, grupos assincronos, I/O e sincronizacao'
  sdc=$f_sdc
  if [[ -f $sdc ]]; then
    for c in create_clock create_generated_clock set_clock_groups set_input_delay set_output_delay \
             set_max_delay set_multicycle_path set_false_path; do
      printf '%-24s %s\n' "$c" "$(grep -c "^$c" "$sdc")"
    done
    echo; grep -E '^create_(generated_)?clock' "$sdc" | cut -c1-150
    echo; awk '/^set_clock_groups/{on=1} on{print} on && !/\\$/{exit}' "$sdc"
  else mostra "$sdc"; fi
  pausa
fi

if quer caixas; then
  titulo '2. PLL mock e memoria como caixas-pretas'
  if [[ -f $d_fm/black_boxes.rpt ]]; then
    grep -E 'minisoc_(pll_mock|memory)' "$d_fm/black_boxes.rpt" | sort -u
  else mostra "$d_fm/black_boxes.rpt"; fi
  grep -hE 'minisoc_(pll_mock|memory).*\(LINT-55\)' "$f_check" 2>/dev/null
  pausa
fi

if quer sintese; then
  titulo '3. Sintese: erros, latches e checagens'
  log=$f_log
  if [[ -f $log ]]; then
    erros=$(grep -c '^Error' "$log"); latches=$(grep -cE '\|[[:space:]]*Latch[[:space:]]*\|' "$log")
    printf 'Erros no log: %s\nLatches inferidos: %s\n' "$erros" "$latches"
    [[ $erros -eq 0 && $latches -eq 0 ]] || falhou=1
  else mostra "$log"; fi
  echo; grep -E '\(LINT-[0-9]+\)|^ *[A-Z].*\([A-Z]+-[0-9]+\) +[0-9]+' "$f_check" 2>/dev/null | grep -vE '^Warning' | head -n 15
  pausa
fi

if quer area; then
  titulo '4. Area (Design Compiler, SAED32 RVT)'
  grep -E 'Number of (cells|combinational|sequential|buf/inv)|area' "$f_area" 2>/dev/null || mostra "$f_area"
  pausa
fi

if quer timing; then
  titulo '5. Timing por cenario (PrimeTime: divisor x dono da RAM)'
  echo 'Folga de setup (ns) por grupo; hold = pior folga de hold. Negativo = viola.'
  printf '\n%-10s %8s %8s %8s %8s %8s %8s %8s\n' cenario clk sys_clk mem_clk spi_sclk reset ram_pin hold
  for d in "$d_pt"/div*; do
    [[ -f $d/wns.rpt ]] || continue
    awk -v c="${d##*/}" '
      $1 == "WNS" && $2 == "max" { v[$3] = sprintf("%+.3f", $4) }
      $1 == "WNS" && $2 == "min" { if (h == "" || $4 < h) h = $4 }
      END { printf "%-10s %8s %8s %8s %8s %8s %8s %+8.3f\n", c, v["clk"], v["sys_clk"],
            v["mem_clk"], v["spi_sclk"], v["**async_default**"], v["**default**"], h }' "$d/wns.rpt"
  done
  echo 'reset = recovery/removal (async_default); ram_pin = orcamento dos pinos da RAM.'
  if [[ -f $d_pt/div1_AES/familias.rpt ]]; then
    printf '\n--- Caminhos criticos em /1: pior caminho por familia ---\n'
    awk '/^### FAMILIA/ { f = $3 } /Startpoint:/ { sp = $2 } /Endpoint:/ { ep = $2 }
         /slack \(/ { printf "%-22s %8s  %s -> %s\n", f, $NF, sp, ep }' "$d_pt/div1_AES/familias.rpt"
  fi
  pausa
fi

if quer potencia; then
  titulo '6. Potencia estimada (DC, atividade padrao)'
  if [[ -f $f_power ]]; then
    awk '$1 == "minisoc_top" && NF >= 6 && $2 ~ /e[+-]/ {
      printf "Comutacao: %.2f mW\nInterna:   %.2f mW\nFuga:      %.2f mW\nTotal:     %.2f mW\n", $2/1e3, $3/1e3, $4/1e9, $5/1e3 }' "$f_power"
    echo '(sys_clk em /1, atividade padrao do DC, sem SAIF)'
  else mostra "$f_power"; fi
  pausa
fi

if quer formal; then
  titulo '7. Equivalencia RTL x netlist (Formality)'
  log=$d_fm/equivalence.log
  if [[ -f $log ]]; then
    grep -E 'Verification (SUCCEEDED|FAILED|INCONCLUSIVE)|Passing|Failing|Aborted|Unverified' "$log" | tail -n 8
    grep -q 'Verification SUCCEEDED' "$log" || falhou=1
  else mostra "$log"; fi
  pausa
fi

if quer netlist; then
  titulo '8. Netlist entregue'
  n=$f_net
  if [[ -f $n ]]; then
    printf 'Arquivo: %s\nLinhas: %s\nModulos: %s\nsha256: %s\n' "${n#$pkg/}" "$(wc -l < "$n")" \
      "$(grep -c '^module' "$n")" "$(sha256sum "$n" | cut -c1-16)"
  else mostra "$n"; fi
fi

titulo 'Resumo'
if [[ $falhou -eq 0 ]]; then echo 'DEMO W08 PASS'; else echo 'DEMO W08: ha itens a conferir acima'; fi
echo 'Relatorio completo: docs/reports/semana_08.md'
exit $falhou
