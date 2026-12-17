#!/usr/bin/env bash
set -uo pipefail
# Numeros com ponto decimal em qualquer idioma do sistema (pt_BR usa virgula).
export LC_ALL=C

# Semana 8 antes e depois do plano de correcao, lado a lado, a partir dos
# relatorios (sem rodar as ferramentas).
# Uso: bash scripts/demo_w08_compara.sh [ANTES] [DEPOIS]
#   ANTES:  pasta semana_08 do pacote da entrega ou uma pasta synth.*/eco.*.
#           Sem ela, usa o pacote em build/entrega_w08.*/ (ou em
#           ../project_w07/build/); sem pacote, usa os numeros publicados no
#           relatorio da Semana 8 (docs/reports/semana_08.md).
#   DEPOIS: pasta synth.*/eco.* de uma rodada. Sem ela, a rodada mais recente
#           em build/synopsys/minisoc_top/ deste clone.
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
antes=${1:-${ANTES:-}}
depois=${2:-${DEPOIS:-}}
[[ -n $antes ]] || antes=$(ls -1dt "$root"/build/entrega_w08.*/semana_08 "$root"/../project_w07/build/entrega_w08.*/semana_08 2>/dev/null | head -n 1)
if [[ -z $depois ]]; then
  depois=$(ls -1dt "$root"/build/synopsys/minisoc_top/synth.*/eco.* 2>/dev/null | head -n 1)
  [[ -n $depois ]] || depois=$(ls -1dt "$root"/build/synopsys/minisoc_top/synth.* 2>/dev/null | head -n 1)
fi
if [[ -z $depois || ! -d $depois ]]; then
  {
    echo "Rodada corrigida nao encontrada${depois:+: $depois}."
    echo 'Passe DEPOIS=<pasta eco.* ou synth.*> ou rode o fluxo neste clone (make synth-synopsys, eco-synopsys, sta-synopsys, equiv-synopsys).'
  } >&2
  exit 2
fi
[[ -z $antes || -d $antes ]] || { echo "ANTES nao e uma pasta: $antes" >&2; exit 2; }

# Le uma origem (pacote ou rodada) e grava, por cenario, a linha
# "cenario clk sys_clk reset hold viol cap tran", seguida de area, celulas,
# potencia e pontos do Formality.
le_origem() {
  local o=$1 pt area power fm
  if [[ -d $o/dc || -f $o/LEIAME.txt ]]; then
    pt=$o/pt; area=$o/dc/area.rpt; power=$o/dc/power.rpt; fm=$o/fm/equivalence.log
  else
    pt=$(ls -1dt "$o"/sta.* 2>/dev/null | head -n 1)
    area=$o/reports/area.rpt; power=$o/reports/power.rpt
    fm=$(ls -1dt "$o"/equiv.* 2>/dev/null | head -n 1)/equivalence.log
  fi
  local d c
  for d in "${pt:-/nao-existe}"/div*; do
    [[ -d $d ]] || continue
    c=${d##*/}
    awk -v c="$c" '
      $1 == "WNS" && $2 == "max" { v[$3] = $4 }
      $1 == "WNS" && $2 == "min" { if (h == "" || $4 < h) h = $4 }
      END { printf "CEN %s %s %s %s %s", c, (("clk" in v) ? v["clk"] : "-"),
            (("sys_clk" in v) ? v["sys_clk"] : "-"),
            (("**async_default**" in v) ? v["**async_default**"] : "-"), (h == "" ? "-" : h) }' "$d/wns.rpt" 2>/dev/null ||
      printf 'CEN %s - - - -' "$c"
    # Sem linha NUM, o PT nao achou violacao de setup naquele cenario.
    if [[ -f $d/global_setup.rpt ]]; then
      printf ' %s' "$(awk '$1 == "NUM" { n = $2 } END { print (n == "" ? 0 : n) }' "$d/global_setup.rpt")"
    else printf ' -'; fi
    awk '/^[[:space:]]*(max_capacitance|max_transition)[[:space:]]*$/ { s = $1; next }
         /^[[:space:]]*(max_delay|min_delay|recovery|removal|min_period|min_pulse_width|clock_gating|max_fanout|min_capacitance|min_transition)/ { s = ""; next }
         /VIOLATED/ && s != "" { n[s]++ }
         END { printf " %d %d\n", n["max_capacitance"], n["max_transition"] }' "$d/violations.rpt" 2>/dev/null || echo ' - -'
  done
  printf 'AREA %s\n' "$(awk '/Total cell area/ { printf "%.2f", $NF; exit }' "$area" 2>/dev/null | grep . || echo -)"
  printf 'CELULAS %s\n' "$(awk '/Number of cells/ { print $NF; exit }' "$area" 2>/dev/null | grep . || echo -)"
  printf 'POTENCIA %s\n' "$(awk '$1 == "minisoc_top" && NF >= 6 && $2 ~ /e[+-]/ { printf "%.1f", $5/1e3; exit }' "$power" 2>/dev/null | grep . || echo -)"
  printf 'FM %s\n' "$(awk '/Passing compare points/ { n = $1 } END { if (n != "") print n }' "$fm" 2>/dev/null | grep . || echo -)"
}

# Numeros da Semana 8 publicados em docs/reports/semana_08.md, para quando o
# pacote da entrega nao esta nesta maquina.
w08_publicado() {
  local c s r v
  for c in div1_AES div1_MEM div2_AES div2_MEM div4_AES div4_MEM div8_AES div8_MEM; do
    case $c in
      div1_*) s=-1.362; r=-0.335; v=2900 ;;
      div2_AES) s=-0.862; r=0.102; v=895 ;;
      div2_MEM) s=-0.862; r=0.102; v=893 ;;
      *) s=0.068; r=0.102; v=0 ;;
    esac
    echo "CEN $c 0.040 $s $r 0.057 $v - -"
  done
  printf 'AREA 84482.04\nCELULAS 27943\nPOTENCIA 68.7\nFM 4425\n'
}

if [[ -n $antes ]]; then
  antes=$(cd "$antes" && pwd); dados_antes=$(le_origem "$antes"); rotulo_antes=$antes
else
  dados_antes=$(w08_publicado); rotulo_antes='numeros do relatorio da Semana 8 (pacote nao encontrado nesta maquina)'
fi
depois=$(cd "$depois" && pwd); dados_depois=$(le_origem "$depois")
campo() { awk -v k="$2" '$1 == k { print $2; exit }' <<< "$1"; }

printf '\n==================================================\n Semana 8: antes x depois do plano de correcao\n==================================================\n'
printf 'Antes:  %s\nDepois: %s\n' "$rotulo_antes" "$depois"
printf '\nFolgas em ns (negativo = viola); viol = endpoints de setup violados; - = sem dado.\n'
printf '\n%-9s | %8s %8s | %8s %8s | %8s %8s | %7s %7s | %6s %6s\n' cenario 'clk' '' 'sys_clk' '' 'reset' '' 'hold' '' 'viol' ''
printf '%-9s | %8s %8s | %8s %8s | %8s %8s | %7s %7s | %6s %6s\n' '' antes depois antes depois antes depois antes depois antes depois
falhou=0; total_antes=0; total_depois=0; cap_antes=0; cap_depois=0
while read -r _ c clk sys rst hold viol cap tran; do
  read -r _ _ clk2 sys2 rst2 hold2 viol2 cap2 tran2 < <(grep "^CEN $c " <<< "$dados_depois" || echo "CEN $c - - - - - - -")
  fmt() { [[ $1 == - ]] && printf '%s' - || awk -v x="$1" 'BEGIN { printf "%+.3f", x }'; }
  printf '%-9s | %8s %8s | %8s %8s | %8s %8s | %7s %7s | %6s %6s\n' "$c" \
    "$(fmt "$clk")" "$(fmt "$clk2")" "$(fmt "$sys")" "$(fmt "$sys2")" "$(fmt "$rst")" "$(fmt "$rst2")" \
    "$(fmt "$hold")" "$(fmt "$hold2")" "$viol" "$viol2"
  [[ $viol =~ ^[0-9]+$ ]] && total_antes=$((total_antes + viol))
  [[ $viol2 =~ ^[0-9]+$ ]] && total_depois=$((total_depois + viol2))
  [[ $cap =~ ^[0-9]+$ && $((cap + tran)) -gt $cap_antes ]] && cap_antes=$((cap + tran))
  [[ $cap2 =~ ^[0-9]+$ && $((cap2 + tran2)) -gt $cap_depois ]] && cap_depois=$((cap2 + tran2))
  [[ $viol2 == - || $cap2 == - ]] && falhou=1
  for x in "$clk2" "$sys2" "$rst2" "$hold2"; do
    [[ $x == - ]] && continue
    awk -v x="$x" 'BEGIN { exit !(x < 0) }' && falhou=1
  done
  [[ $viol2 =~ ^[0-9]+$ && $viol2 -gt 0 ]] && falhou=1
done < <(grep '^CEN ' <<< "$dados_antes")

printf '\n%-30s %14s %14s\n' '' antes depois
printf '%-30s %14s %14s\n' 'Setup violado (soma, 8 cen.)' "$total_antes" "$total_depois"
if [[ -n $antes ]]; then printf '%-30s %14s %14s\n' 'DRC cap+tran (pior cenario)' "$cap_antes" "$cap_depois"
else printf '%-30s %14s %14s\n' 'DRC de capacitancia' '333' "$cap_depois"; fi
printf '%-30s %14s %14s\n' 'Area (um2)' "$(campo "$dados_antes" AREA)" "$(campo "$dados_depois" AREA)"
printf '%-30s %14s %14s\n' 'Celulas' "$(campo "$dados_antes" CELULAS)" "$(campo "$dados_depois" CELULAS)"
printf '%-30s %14s %14s\n' 'Potencia (mW)' "$(campo "$dados_antes" POTENCIA)" "$(campo "$dados_depois" POTENCIA)"
printf '%-30s %14s %14s\n' 'Formality (pontos)' "$(campo "$dados_antes" FM)" "$(campo "$dados_depois" FM)"
[[ $cap_depois -eq 0 ]] || falhou=1

printf '\n==================================================\n Resumo\n==================================================\n'
if [[ $falhou -eq 0 ]]; then echo 'DEPOIS: 8 cenarios sem violacao de setup, hold, recovery ou DRC'
else echo 'DEPOIS: ha violacoes ou dados faltando, veja a tabela'; fi
echo 'Detalhes: docs/reports/semana_08.md (antes) e docs/reports/plano_correcao.md (depois)'
exit $falhou
