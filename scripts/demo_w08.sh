#!/usr/bin/env bash
set -uo pipefail

# Demonstracao da Semana 8 a partir do pacote da entrega (sem rodar as ferramentas).
# Uso: bash scripts/demo_w08.sh [tudo|sdc|caixas|sintese|area|timing|potencia|formal|netlist] [PACOTE]
#   PACOTE: pasta semana_08 da entrega. Sem ela, usa a mais recente em
#   build/entrega_w08.*/ deste clone ou de ../project_w07/build/.
etapas='tudo sdc caixas sintese area timing potencia formal netlist'
etapa=${1:-tudo}
[[ " $etapas " == *" $etapa "* ]] || { echo "Uso: bash $0 [${etapas// /|}] [PACOTE]" >&2; exit 2; }

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
pkg=${2:-${PACOTE:-}}
if [[ -z $pkg ]]; then
  pkg=$(ls -1dt "$root"/build/entrega_w08.*/semana_08 "$root"/../project_w07/build/entrega_w08.*/semana_08 2>/dev/null | head -n 1)
fi
[[ -n $pkg && -d $pkg ]] || { echo 'Pacote da entrega nao encontrado: passe PACOTE=<.../semana_08>.' >&2; exit 2; }
pkg=$(cd "$pkg" && pwd)

titulo() { printf '\n==================================================\n %s\n==================================================\n' "$1"; }
pausa() { [[ $etapa == tudo && -t 0 ]] && read -r -p $'\n[Enter para continuar] ' _; return 0; }
mostra() { if [[ -f $1 ]]; then cat "$1"; else echo "(nao encontrado: ${1#$pkg/})"; fi; }
quer() { [[ $etapa == tudo || $etapa == "$1" ]]; }
falhou=0

titulo "Pacote: $pkg"
[[ -f $pkg/LEIAME.txt ]] && grep -E '^(MiniSoC|gerado|origem|dc:|pt:|fm:)' "$pkg/LEIAME.txt"
if [[ -f $pkg/MANIFEST.sha256 ]]; then
  if (cd "$pkg" && sha256sum --quiet -c MANIFEST.sha256 > /dev/null 2>&1); then
    echo 'Integridade: MANIFEST.sha256 confere'
  else echo 'Integridade: MANIFEST.sha256 NAO confere'; falhou=1; fi
fi
pausa

if quer sdc; then
  titulo '1. SDC: clocks, grupos assincronos, I/O e sincronizacao'
  sdc=$pkg/sdc/minisoc_top_synthesis.sdc
  if [[ -f $sdc ]]; then
    for c in create_clock create_generated_clock set_clock_groups set_input_delay set_output_delay \
             set_max_delay set_multicycle_path set_false_path; do
      printf '%-24s %s\n' "$c" "$(grep -c "^$c" "$sdc")"
    done
    echo; grep -E '^create_(generated_)?clock' "$sdc" | cut -c1-150
    echo; grep -E '^set_clock_groups' "$sdc" | cut -c1-200
  else mostra "$sdc"; fi
  pausa
fi

if quer caixas; then
  titulo '2. PLL mock e memoria como caixas-pretas'
  mostra "$pkg/fm/black_boxes.rpt" | head -n 30
  pausa
fi

if quer sintese; then
  titulo '3. Sintese: erros, latches e checagens'
  log=$pkg/dc/synthesis.log
  if [[ -f $log ]]; then
    erros=$(grep -c '^Error' "$log"); latches=$(grep -cE '\|[[:space:]]*Latch[[:space:]]*\|' "$log")
    printf 'Erros no log: %s\nLatches inferidos: %s\n' "$erros" "$latches"
    [[ $erros -eq 0 && $latches -eq 0 ]] || falhou=1
  else mostra "$log"; fi
  echo; grep -E '\(LINT-[0-9]+\)|^ *[A-Z].*\([A-Z]+-[0-9]+\) +[0-9]+' "$pkg/dc/check_design.rpt" 2>/dev/null | grep -vE '^Warning' | head -n 15
  pausa
fi

if quer area; then
  titulo '4. Area (Design Compiler, SAED32 RVT)'
  grep -E 'Number of (cells|combinational|sequential|buf/inv)|area' "$pkg/dc/area.rpt" 2>/dev/null || mostra "$pkg/dc/area.rpt"
  pausa
fi

if quer timing; then
  titulo '5. Timing por cenario (PrimeTime: divisor x dono da RAM)'
  for d in "$pkg"/pt/div*; do
    [[ -d $d ]] || continue
    printf '\n--- %s ---\n' "${d##*/}"
    if [[ -f $d/wns.rpt ]]; then cat "$d/wns.rpt"
    else grep -iE 'slack|wns' "$d/global_setup.rpt" 2>/dev/null | head -n 8; fi
  done
  if [[ -f $pkg/pt/div1_AES/familias.rpt ]]; then
    printf '\n--- Caminhos criticos em /1 (pior por familia) ---\n'; head -n 25 "$pkg/pt/div1_AES/familias.rpt"
  fi
  pausa
fi

if quer potencia; then
  titulo '6. Potencia estimada (DC, atividade padrao)'
  if [[ -f $pkg/dc/power.rpt ]]; then
    grep -E 'Total Dynamic|Cell Leakage|^ *Total|Internal|Switching|minisoc_top' "$pkg/dc/power.rpt" | head -n 20
  else mostra "$pkg/dc/power.rpt"; fi
  pausa
fi

if quer formal; then
  titulo '7. Equivalencia RTL x netlist (Formality)'
  log=$pkg/fm/equivalence.log
  if [[ -f $log ]]; then
    grep -E 'Verification (SUCCEEDED|FAILED|INCONCLUSIVE)|Passing|Failing|Aborted|Unverified' "$log" | tail -n 8
    grep -q 'Verification SUCCEEDED' "$log" || falhou=1
  else mostra "$log"; fi
  pausa
fi

if quer netlist; then
  titulo '8. Netlist entregue'
  n=$pkg/netlist/minisoc_top.v
  if [[ -f $n ]]; then
    printf 'Arquivo: %s\nLinhas: %s\nModulos: %s\nsha256: %s\n' "${n#$pkg/}" "$(wc -l < "$n")" \
      "$(grep -c '^module' "$n")" "$(sha256sum "$n" | cut -c1-16)"
  else mostra "$n"; fi
fi

titulo 'Resumo'
if [[ $falhou -eq 0 ]]; then echo 'DEMO W08 PASS'; else echo 'DEMO W08: ha itens a conferir acima'; fi
echo 'Relatorio completo: docs/reports/semana_08.md'
exit $falhou
