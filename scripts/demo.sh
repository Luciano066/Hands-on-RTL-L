#!/usr/bin/env bash
set -uo pipefail

# Demonstracao das verificacoes do RTL v1.0, em etapas com titulo.
# Uso: bash scripts/demo.sh [tudo|interfaces|modelo|regressao|lint]
#   interfaces: portas do minisoc_top
#   modelo:     teste do top com os 14 passos da secao 9
#   regressao:  as 12 suites
#   lint:       lint do VCS resumido por tipo
etapa=${1:-tudo}
case $etapa in tudo|interfaces|modelo|regressao|lint) ;; *)
  echo "Uso: bash $0 [tudo|interfaces|modelo|regressao|lint]" >&2; exit 2 ;;
esac

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
cd "$root"
command -v vcs >/dev/null || { echo 'VCS fora do PATH: rode source /Tools/synopsys-scripts/snps.sh' >&2; exit 2; }

titulo() { printf '\n==================================================\n %s\n==================================================\n' "$1"; }
pausa() { [[ $etapa == tudo && -t 0 ]] && read -r -p $'\n[Enter para continuar] ' _; return 0; }
falhou=0

if [[ $etapa == tudo || $etapa == interfaces ]]; then
  titulo '1. Interfaces de topo (Block Guide, secao 3)'
  awk '/^module minisoc_top \(/,/\);/' rtl/minisoc_top.sv
  pausa
fi

if [[ $etapa == tudo || $etapa == modelo ]]; then
  titulo '2. Ponta a ponta: 14 passos do modelo de programacao (secao 9)'
  saida=$(bash scripts/run_vcs.sh top 2>&1); rc=$?
  printf '%s\n' "$saida"
  log=$(sed -n 's/^Logs: //p' <<< "$saida")/test-minisoc-top/simulation.log
  if [[ -f $log ]]; then grep 'MODELO' "$log"; fi
  [[ $rc -eq 0 ]] || falhou=1
  pausa
fi

if [[ $etapa == tudo || $etapa == regressao ]]; then
  titulo '3. Regressao completa (12 suites)'
  bash scripts/run_vcs.sh regression || falhou=1
  pausa
fi

if [[ $etapa == tudo || $etapa == lint ]]; then
  titulo '4. Lint do VCS (+lint=all) no minisoc_top'
  mkdir -p build/lint
  fontes=$(make --no-print-directory list-minisoc-rtl | sed "s|^|$root/|")
  ( cd build/lint && vcs -full64 -sverilog +lint=all -top minisoc_top $fontes > lint_vcs.log 2>&1 )
  if grep -qE '^Error-' build/lint/lint_vcs.log; then
    grep -A4 -E '^Error-' build/lint/lint_vcs.log | head -20; falhou=1
  else
    printf 'Erros: 0   Avisos: %s\n' "$(grep -c 'Lint-\[' build/lint/lint_vcs.log)"
    grep 'Lint-\[' build/lint/lint_vcs.log | sort | uniq -c | sort -rn
    echo 'Classificacao: docs/reports/rtl_v1.0_integracao.md, secao 5.'
  fi
fi

titulo 'Resumo'
if [[ $falhou -eq 0 ]]; then echo 'DEMO PASS'; else echo 'DEMO FALHOU: veja as mensagens acima'; fi
exit $falhou
