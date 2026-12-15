#!/usr/bin/env bash
set -uo pipefail

# Demonstracao da Semana 9 (equivalencia no Formality) a partir dos
# relatorios ja gravados; nao roda ferramenta.
# Uso: bash scripts/demo_w09.sh [tudo|fluxo|caixas|resultado|naolidos|diagnostico] [SYNTH_DIR]
#   SYNTH_DIR: pasta eco.* (ou synth.*) do fluxo Synopsys. Sem ela, usa
#   SYNTH_DIR do ambiente e depois a rodada mais recente em
#   build/synopsys/minisoc_top/ deste clone. Usa o equiv.*, o diag_rtl.* e o
#   diag_netlist.* mais recentes dentro dela, e o equiv.* da sintese (pasta
#   de cima) quando existir.
etapas='tudo fluxo caixas resultado naolidos diagnostico'
etapa=${1:-tudo}
[[ " $etapas " == *" $etapa "* ]] || { echo "Uso: bash $0 [${etapas// /|}] [SYNTH_DIR]" >&2; exit 2; }

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
cd "$root"
dir=${2:-${SYNTH_DIR:-}}
if [[ -z $dir ]]; then
  dir=$(ls -1dt build/synopsys/minisoc_top/synth.*/eco.* 2>/dev/null | head -n 1)
  [[ -n $dir ]] || dir=$(ls -1dt build/synopsys/minisoc_top/synth.* 2>/dev/null | head -n 1)
fi
if [[ -z $dir || ! -d $dir ]]; then
  {
    echo "Nenhuma rodada do fluxo encontrada${dir:+ em $dir}."
    echo "Procurei em $root/build/synopsys/minisoc_top/synth.*."
    echo 'A pasta build/ nao vem com o git clone. Opcoes:'
    echo '  make demo-w09 SYNTH_DIR=<pasta eco.* ou synth.* de uma rodada>'
    echo '  ou rode o fluxo neste clone: make synth-synopsys, eco-synopsys, equiv-synopsys e equiv-diag-synopsys'
  } >&2
  exit 2
fi
dir=$(cd "$dir" && pwd)
ultimo() { ls -1dt "$1"/$2.* 2>/dev/null | head -n 1; }
eq=$(ultimo "$dir" equiv)
eq_synth=''
[[ ${dir##*/} == eco.* ]] && eq_synth=$(ultimo "$(dirname "$dir")" equiv)
diag_rtl=$(ultimo "$dir" diag_rtl)
diag_net=$(ultimo "$dir" diag_netlist)

titulo() { printf '\n==================================================\n %s\n==================================================\n' "$1"; }
pausa() { [[ $etapa == tudo && -t 0 ]] && read -r -p $'\n[Enter para continuar] ' _; return 0; }
quer() { [[ $etapa == tudo || $etapa == "$1" ]]; }
falta() { echo "(nao encontrado: $1)"; falhou=1; }
# Bloco do log com o titulo na linha de asteriscos, ate a proxima linha de asteriscos.
bloco() {
  awk -v t="$2" '/^\*{5,}/ && index($0, t) { p = 1; print; next }
                 p { print; if (/^\*{10,}/) exit }' "$1"
}
# Linhas de contagem do bloco de verify.
contagem() {
  bloco "$1" 'Verification Results' |
    grep -E 'Verification (SUCCEEDED|FAILED)|compare points|Matched Compare|^-{20,}$|Passing \(|Failing \(|Unread  '
}
falhou=0

titulo "Rodada: $dir"
for r in "$eq_synth" "$eq" "$diag_rtl" "$diag_net"; do
  [[ -n $r ]] && echo "  ${r#$(dirname "$dir")/}"
done
pausa

if quer fluxo; then
  titulo '1. Fluxo: RTL (referencia) x netlist (implementacao)'
  grep -nE 'synopsys_auto_setup|set_svf|read_db|read_sverilog -r|read_verilog -i|set_top|set_black_box|^    match|\[verify\]' syn/fm_minisoc_top.tcl
  echo
  echo 'Comandos: make equiv-synopsys SYNTH_DIR=...   make equiv-diag-synopsys SYNTH_DIR=... MUTACAO=rtl|netlist'
  pausa
fi

if quer caixas; then
  titulo '2. PLL mock e memoria como caixas-pretas, nos dois lados'
  if [[ -n $eq && -f $eq/black_boxes.rpt ]]; then
    awk '/^####/ && /LIBRARY/ { lib = $0; work = (lib ~ /WORK/) }
         /Instances *:/ { split($0, f, ":"); if (work && f[2] + 0 > 0) {
           if (lib != shown) { print lib; shown = lib }; print "  " prev; print "  " $0 } }
         NF && !/Instances *:/ { prev = $0 }' "$eq/black_boxes.rpt"
  else falta "${eq:-equiv.*}/black_boxes.rpt"; fi
  pausa
fi

if quer resultado; then
  titulo '3. Match e verify'
  for r in "$eq_synth" "$eq"; do
    [[ -n $r ]] || continue
    log=$r/equivalence.log
    echo "--- ${r#$(dirname "$dir")/}"
    if [[ -f $log ]]; then
      bloco "$log" 'Matching Results' | grep -E 'matched|Unmatched'
      contagem "$log"
      grep -q 'Verification SUCCEEDED' "$log" || falhou=1
    else falta "$log"; fi
    echo
  done
  [[ -n $eq ]] || falta 'equiv.*'
  if [[ -n $eq && -f $eq/guidance.rpt ]]; then
    echo '--- Guidance do SVF'
    grep -E '^Total' "$eq/guidance.rpt"
  fi
  for f in unmatched unverified aborted failing; do
    [[ -n $eq && -f $eq/$f.rpt ]] && printf '%-11s %s\n' "$f:" "$(grep -m 1 -E '^(No |[0-9]+ )' "$eq/$f.rpt")"
  done
  pausa
fi

if quer naolidos; then
  titulo '4. Pontos nao lidos (so no RTL) e motivo'
  if [[ -n $eq && -f $eq/unread.rpt ]]; then
    grep -E '^ *Ref ' "$eq/unread.rpt" | awk '{ print $NF }' | sed -E 's|^r:/WORK/minisoc_top/||; s/_reg(\[|$)/\1/' |
      while read -r p; do
        case $p in
          spi/rx/overrun*) m='so alimenta overrun_o, sem conexao no topo' ;;
          spi/rx/frame_reject_o|spi/long_reject_q|spi/act_reject_q|spi/command_reject_o)
            m='so alimenta command_reject_o, sem conexao no topo' ;;
          'spi/read_sel_q[13]') m='seleciona VERSION_VALUE = 0 (P24)' ;;
          *) m='VERIFICAR' ;;
        esac
        printf '  %-34s %s\n' "$p" "$m"
      done
    echo 'Relatorio: docs/reports/semana_09.md, secao Pontos nao lidos.'
  else falta "${eq:-equiv.*}/unread.rpt"; fi
  pausa
fi

if quer diagnostico; then
  titulo '5. Exercicio de diagnostico: alteracao intencional'
  for r in "$diag_rtl" "$diag_net"; do
    [[ -n $r ]] || continue
    log=$r/equivalence.log
    echo "--- ${r##*/}"
    [[ -f $r/mutacao.txt ]] && cat "$r/mutacao.txt"
    if [[ -f $log ]]; then
      contagem "$log"
      grep -qx 'MINISOC_FM_DIAG_DONE' "$log" && echo 'Diferenca detectada: MINISOC_FM_DIAG_DONE' || falhou=1
    else falta "$log"; fi
    if [[ -f $r/failing.rpt ]]; then
      echo 'Pontos com falha por registrador:'
      awk '$1 == "Ref" && $3 ~ /^r:/ { p = $3; sub(/^r:\/WORK\/[^/]*\//, "", p); sub(/(_[0-9]+_)+$/, "", p); n[p]++ }
           END { for (p in n) printf "  %4d  %s\n", n[p], p }' "$r/failing.rpt" | sort -k2
    fi
    [[ -f $r/analise.rpt ]] && grep -E '^Found ' "$r/analise.rpt"
    echo
  done
  [[ -n $diag_rtl && -n $diag_net ]] || falta 'diag_rtl.* ou diag_netlist.*'
  pausa
fi

titulo 'Resumo'
if [[ $falhou -eq 0 ]]; then echo 'DEMO W09 PASS'; else echo 'DEMO W09: ha itens a conferir acima'; fi
echo 'Relatorio completo: docs/reports/semana_09.md'
exit $falhou
