#!/usr/bin/env bash
set -euo pipefail

# Compila uma suite com VCS em modo de depuracao e abre a forma de onda.
# Uso: bash scripts/wave_vcs.sh SUITE [verdi|dve|fsdb|vcd]
#   verdi (padrao): abre o Verdi interativo; adicione sinais e clique em Run.
#   dve:  abre o DVE interativo.
#   fsdb: roda em lote, grava build/wave/SUITE/onda.fsdb e abre no Verdi.
#   vcd:  roda em lote e grava build/wave/SUITE/onda.vcd (sem abrir tela).
suites='top engine ownership memory pll spi spi-cdc core key dp transforms smoke'
case "${1:-}" in
  top) target=test-minisoc-top ;;
  engine) target=test-aes-engine ;;
  ownership) target=test-ownership ;;
  memory) target=test-memory ;;
  pll) target=test-pll ;;
  spi) target=test-spi ;;
  spi-cdc) target=test-spi-cdc ;;
  core) target=test-aes-core ;;
  key) target=test-aes-key ;;
  dp) target=test-aes-dp ;;
  transforms) target=test-aes-transforms ;;
  smoke) target=smoke ;;
  *) printf 'Uso: bash %s {%s} [verdi|dve|fsdb|vcd]\n' "$0" "${suites// /|}" >&2; exit 2 ;;
esac
mode=${2:-verdi}
case $mode in verdi|dve|fsdb|vcd) ;; *) echo "Modo invalido: $mode" >&2; exit 2 ;; esac

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
cd "$root"
command -v vcs >/dev/null || { echo 'VCS fora do PATH: rode source /Tools/synopsys-scripts/snps.sh' >&2; exit 2; }
if [[ $mode == verdi || $mode == fsdb ]]; then
  command -v verdi >/dev/null || { echo 'Verdi fora do PATH; tente o modo dve ou vcd.' >&2; exit 2; }
fi
if [[ $mode != vcd && -z ${DISPLAY:-} ]]; then
  echo 'Sem tela grafica ($DISPLAY vazio). Entre com ssh -X ou use o modo vcd.' >&2; exit 2
fi

recipe=$(make --no-print-directory -n IVERILOG=iverilog "$target")
line=$(awk '/^iverilog -g2012 -Wall -s / {print}' <<< "$recipe")
[[ -n $line && $line != *$'\n'* ]] || { echo "Comando de compilacao nao encontrado para $target." >&2; exit 2; }
read -r -a cmd <<< "$line"
top=${cmd[4]}
sources=()
for source in "${cmd[@]:7}"; do sources+=("$root/$source"); done

dir=$root/build/wave/$1
mkdir -p "$dir"
cd "$dir"
[[ -e tb ]] || ln -s "$root/tb" tb  # Mantem os caminhos relativos de $readmemh.
printf '[%s] %s em %s\n' "$1" "$top" "$dir"

vcs -full64 -sverilog -kdb -lca -debug_access+all -top "$top" -o simv "${sources[@]}" > compile.log 2>&1 || {
  tail -n 30 compile.log >&2; exit 1;
}

case $mode in
  verdi) ./simv -verdi ;;
  dve) ./simv -gui ;;
  fsdb)
    printf 'fsdbDumpfile onda.fsdb\nfsdbDumpvars 0 %s +all\nrun\nquit\n' "$top" > dump.ucli
    ./simv -ucli -do dump.ucli > simulation.log 2>&1 || { tail -n 30 simulation.log >&2; exit 1; }
    grep -E 'TEST PASS|^PASS$' simulation.log || true
    verdi -ssf onda.fsdb -dbdir simv.daidir &
    ;;
  vcd)
    printf 'dump -file onda.vcd -type VCD\ndump -add %s -depth 0\nrun\nquit\n' "$top" > dump.ucli
    ./simv -ucli -do dump.ucli > simulation.log 2>&1 || { tail -n 30 simulation.log >&2; exit 1; }
    grep -E 'TEST PASS|^PASS$' simulation.log || true
    printf 'Forma de onda: %s/onda.vcd\n' "$dir"
    ;;
esac
