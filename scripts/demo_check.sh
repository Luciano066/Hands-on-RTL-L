#!/usr/bin/env bash
set -uo pipefail

# Checagem antes da apresentacao: ambiente, ferramentas e os dados que cada
# demonstracao le. Nao roda ferramenta nem altera arquivo.
# Uso: bash scripts/demo_check.sh [SYNTH_DIR]
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
cd "$root"
problemas=0
ok() { printf '  [ok]    %s\n' "$1"; }
nok() { printf '  [FALTA] %s\n          -> %s\n' "$1" "$2"; problemas=$((problemas + 1)); }
titulo() { printf '\n=== %s ===\n' "$1"; }

titulo 'Ambiente'
ok "pasta: $root"
if (( BASH_VERSINFO[0] >= 4 )); then ok "bash $BASH_VERSION"
else nok "bash $BASH_VERSION" 'os scripts precisam de bash 4 ou mais novo'; fi
if git rev-parse --git-dir > /dev/null 2>&1; then
  ok "git: $(git rev-parse --abbrev-ref HEAD) em $(git log -1 --format='%h %s' | cut -c1-70)"
  if [[ -n $(git status --porcelain --untracked-files=no) ]]; then
    nok 'arquivos versionados com alteracao local' 'git status; git stash ou git checkout -- <arquivo>'
  else ok 'sem alteracao local nos arquivos versionados'; fi
else nok 'nao e um clone git' 'entre na pasta do clone (ex.: cd ~/minisoc_migration/minisoc_git)'; fi
cr=$(awk '/\r$/ { print FILENAME; nextfile }' Makefile scripts/*.sh syn/*.tcl 2>/dev/null | head -n 3 | tr '\n' ' ')
if [[ -z $cr ]]; then ok 'scripts com fim de linha LF'
else nok "fim de linha CRLF em: $cr" 'clone de novo no Linux, ou git config core.autocrlf false e git checkout -- .'; fi

titulo 'Ferramentas no PATH'
for t in make sha256sum; do
  command -v "$t" > /dev/null && ok "$t" || nok "$t" "instale $t ou use a maquina do laboratorio"
done
for t in vcs dc_shell pt_shell fm_shell; do
  command -v "$t" > /dev/null && ok "$t" || nok "$t" 'source /Tools/synopsys-scripts/snps.sh (em toda sessao SSH nova)'
done

titulo 'Dados de cada demonstracao'
ok 'make demo: usa so o RTL do clone e o VCS'
dir=${1:-${SYNTH_DIR:-}}
if [[ -z $dir ]]; then
  dir=$(ls -1dt build/synopsys/minisoc_top/synth.*/eco.* 2>/dev/null | head -n 1)
  [[ -n $dir ]] || dir=$(ls -1dt build/synopsys/minisoc_top/synth.* 2>/dev/null | head -n 1)
fi
pacote=$(ls -1dt build/entrega_w08.*/semana_08 ../project_w07/build/entrega_w08.*/semana_08 2>/dev/null | head -n 1)
dica='rode o fluxo neste clone (make synth-synopsys, eco-synopsys, sta-synopsys, equiv-synopsys) ou passe SYNTH_DIR=<pasta de outro clone>'
if [[ -n $pacote ]]; then ok "make demo-w08: pacote $pacote"
elif [[ -n $dir && -d $dir ]]; then
  if [[ -f $dir/reports/area.rpt ]] && ls -d "$dir"/sta.* > /dev/null 2>&1 && ls -d "$dir"/equiv.* > /dev/null 2>&1; then
    ok "make demo-w08: rodada $dir"
  else nok "make demo-w08: $dir sem reports/, sta.* ou equiv.*" "$dica"; fi
else nok 'make demo-w08: nenhum pacote nem rodada em build/' "$dica"; fi
if [[ -n $dir && -d $dir ]]; then
  faltam=''
  for r in equiv diag_rtl diag_netlist; do ls -d "$dir"/$r.* > /dev/null 2>&1 || faltam+=" $r.*"; done
  if [[ -z $faltam ]]; then ok "make demo-w09: rodada $dir"
  else nok "make demo-w09: $dir sem$faltam" "make equiv-synopsys / equiv-diag-synopsys MUTACAO=rtl e netlist com SYNTH_DIR=$dir"; fi
else nok 'make demo-w09: nenhuma rodada em build/' "$dica"; fi

titulo 'Resultado'
if (( problemas == 0 )); then echo 'DEMO CHECK OK: todas as demonstracoes tem o que precisam'
else echo "DEMO CHECK: $problemas item(ns) a resolver antes da apresentacao"; fi
exit $(( problemas > 0 ))
