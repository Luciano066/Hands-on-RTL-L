#!/usr/bin/env bash
# W09: summary of one Formality run (equiv.* or diag_*.*): the diagnostic
# change, warnings by message, the matching and verification results, the
# setup and SVF consistency notes, the black boxes actually instantiated, the
# failing points grouped by register and the head of every point report.
set -u

# RUN_DIR may also be a word: equiv (default: the latest equiv.* of the
# latest run), sintese (the latest equiv.* of the synthesis itself), rtl or
# netlist (the latest diagnostic run of that kind).
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck source=rodada.sh
source "$root/scripts/rodada.sh"
dir=${1:-equiv}
if [[ ! -f $dir/equivalence.log ]]; then
  case $dir in
    equiv) dir=$(ultima_sub "$(ultima_rodada)" equiv) ;;
    sintese) dir=$(ultima_sub "$(ultima_sintese)" equiv) ;;
    rtl|netlist) dir=$(ultima_sub "$(ultima_rodada)" "diag_$dir") ;;
  esac
  [[ -n $dir ]] && printf 'EQUIV_DIR (automatico): %s\n' "$dir" >&2
fi
[[ -n $dir && -f $dir/equivalence.log ]] || {
  echo 'Rodada do Formality nao encontrada: rode make equiv (ou make diag-rtl / diag-netlist) ou passe EQUIV_DIR.' >&2
  exit 2
}
log=$dir/equivalence.log
lines=${MINISOC_FM_SUMMARY_LINES:-40}

titulo() { printf '\n=== %s ===\n' "$1"; }

# One block of the log: from the banner line (asterisks) with the title to
# the next row of asterisks, at most $lines lines (title in any case).
bloco() {
  awk -v t="$1" -v max="$lines" '
    /^\*{5,}/ && index(toupper($0), toupper(t)) { p = 1; print; n = 1; next }
    p { print; if (/^\*{10,}/ || ++n >= max) exit }
    END { if (!p) print "(sem bloco \"" t "\" no log)" }' "$log"
}

# Head of a report without the banner (tool, version, date) and blank lines.
cabeca() {
  # The last line "1" is the return value of the report command.
  awk -v max="$lines" '!/^\*{10,}/ && !/^(Report|Reference|Implementation|Version|Date) *:/ && !/^1$/ && NF {
    print; if (++n >= max) exit }' "$1"
}

titulo "Formality: $(cd "$dir" && pwd)"
grep -E '^(FM_DIAG|FM_REPORT_SKIPPED|MINISOC_FM)' "$log"
printf 'Erros no log: %s\n' "$(grep -c '^Error:' "$log")"

titulo 'Avisos por mensagem (quantidade, codigo, primeiro texto)'
awk '/^Warning:/ {
       id = "sem-codigo"
       if (match($0, /\([A-Z][A-Z0-9_-]*-[0-9]+\)[ \t]*$/)) {
         id = substr($0, RSTART + 1, RLENGTH - 1)
         sub(/\)[ \t]*$/, "", id)
       }
       if (!(id in n)) first[id] = substr($0, 1, 160)
       n[id]++
     }
     END { for (id in n) printf "%4d  %-10s %s\n", n[id], id, first[id] }' "$log" | sort -k2

titulo 'Match'
bloco 'Matching Results'

titulo 'Verify'
bloco 'Verification Results'

titulo 'Auto setup'
bloco 'Synopsys Auto Setup Summary'

titulo 'Consistencia do SVF'
bloco 'Design Consistency Check Summary'
grep -n -i -A3 'consisten' "$log" | grep -v 'See Design Consistency' | head -n "$lines"

if [[ -f $dir/black_boxes.rpt ]]; then
  titulo 'Caixas-pretas com instancia'
  # Design libraries (r:/WORK, i:/WORK): every instantiated black box.
  # Technology libraries: only the number of cells without a functional
  # model (power, isolation and antenna cells read as black boxes).
  awk '/^####/ && /LIBRARY/ { lib = $0; work = (lib ~ /WORK/) }
       /Instances *:/ {
         split($0, f, ":"); count = f[2] + 0
         if (count == 0) empty++
         else if (work) {
           if (lib != shown) { print lib; shown = lib }
           print "  " prev; print "  " $0
         } else tech++
       }
       NF && !/Instances *:/ { prev = $0 }
       END {
         printf "Modelos sem instancia: %d\n", empty
         printf "Celulas de biblioteca sem modelo funcional: %d\n", tech
       }' "$dir/black_boxes.rpt"
fi

if [[ -f $dir/failing.rpt ]] && grep -q '^ *Ref ' "$dir/failing.rpt"; then
  titulo 'Pontos com falha por registrador (lado de referencia)'
  awk '$1 == "Ref" {
         p = $NF
         sub(/^r:\/WORK\/[^\/]+\//, "", p)
         sub(/(_[0-9]+_)+$/, "", p)
         n[p]++
       }
       END { for (p in n) printf "%5d  %s\n", n[p], p }' "$dir/failing.rpt" | sort -k2
fi

if [[ -f $dir/analise.rpt ]]; then
  titulo 'Secoes do analyze_points'
  grep -E '^Found ' "$dir/analise.rpt"
fi

for rpt in guidance svf_rejeitadas unmatched unread unverified failing aborted analise; do
  file=$dir/$rpt.rpt
  [[ -f $file ]] || continue
  titulo "$rpt.rpt ($(wc -l < "$file") linhas)"
  cabeca "$file"
done
exit 0
