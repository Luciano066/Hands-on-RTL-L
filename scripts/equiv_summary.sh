#!/usr/bin/env bash
# W09: summary of one Formality run (equiv.* or diag_*.*): the diagnostic
# change, warnings by message, the matching and verification results, the
# setup and SVF consistency notes, the black boxes actually instantiated, the
# failing points grouped by register and the head of every point report.
set -u

dir=${1:-}
[[ -n $dir && -f $dir/equivalence.log ]] || {
  echo 'Usage: equiv_summary.sh RUN_DIR (a folder with equivalence.log)' >&2
  exit 2
}
log=$dir/equivalence.log
lines=${MINISOC_FM_SUMMARY_LINES:-40}

titulo() { printf '\n=== %s ===\n' "$1"; }

# One block of the log: from the line with the title to the next row of
# asterisks, at most $lines lines.
bloco() {
  awk -v t="$1" -v max="$lines" '
    index($0, t) { p = 1; print; n = 1; next }
    p { print; if (/^\*{10,}/ || ++n >= max) exit }' "$log"
}

# Head of a report without the banner (tool, version, date) and blank lines.
cabeca() {
  awk -v max="$lines" '!/^\*{10,}/ && !/^(Report|Reference|Implementation|Version|Date) *:/ && NF {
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

if [[ -f $dir/black_boxes.rpt ]]; then
  titulo 'Caixas-pretas com instancia'
  awk '/DESIGN LIBRARY/ { lib = $0 }
       /Instances *: *[0-9]+/ {
         count = $NF
         if (count + 0 > 0) {
           if (lib != shown) { print lib; shown = lib }
           print "  " prev; print "  " $0
         } else empty++
       }
       NF && !/Instances *:/ { prev = $0 }
       END { printf "Modelos sem instancia: %d\n", empty }' "$dir/black_boxes.rpt"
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

for rpt in guidance svf_rejeitadas unmatched unread unread_endpoints unverified failing aborted analise; do
  file=$dir/$rpt.rpt
  [[ -f $file ]] || continue
  titulo "$rpt.rpt ($(wc -l < "$file") linhas)"
  cabeca "$file"
done
exit 0
