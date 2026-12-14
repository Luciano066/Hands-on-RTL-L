#!/usr/bin/env bash
# W09: summary of one Formality run (equiv.* or diag_*.*): the diagnostic
# change, the matching and verification results, the SVF guidance, the black
# boxes and the head of every point report.
set -uo pipefail

dir=${1:-}
[[ -n $dir && -f $dir/equivalence.log ]] || {
  echo 'Usage: equiv_summary.sh RUN_DIR (a folder with equivalence.log)' >&2
  exit 2
}
log=$dir/equivalence.log
lines=${MINISOC_FM_SUMMARY_LINES:-40}

titulo() { printf '\n=== %s ===\n' "$1"; }

# Prints one block of the log: from the line with the title to the next row
# of asterisks.
bloco() {
  awk -v t="$1" 'index($0, t) { p = 1; print; next } p { print } p && /^\*{10,}/ { exit }' "$log"
}

titulo "Formality: $(cd "$dir" && pwd)"
grep -E '^(FM_DIAG|FM_REPORT_SKIPPED|MINISOC_FM)' "$log" || true
grep -c '^Warning:' "$log" | sed 's/^/Avisos no log: /'
grep -c '^Error:' "$log" | sed 's/^/Erros no log: /'

titulo 'Match'
bloco 'Matching Results'

titulo 'Verify'
bloco 'Verification Results'

for rpt in guidance svf_rejeitadas black_boxes unmatched unverified failing aborted analise; do
  file=$dir/$rpt.rpt
  [[ -f $file ]] || continue
  titulo "$rpt.rpt ($(wc -l < "$file") linhas)"
  # Skip the report banner (tool, version, date) and blank lines.
  awk '!/^\*{10,}/ && !/^(Report|Reference|Implementation|Version|Date) *:/ && NF' "$file" | head -n "$lines"
done
