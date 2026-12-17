# Funcoes para achar as rodadas do fluxo Synopsys sem digitar caminho.
# Uso: source scripts/rodada.sh (precisa de $root, a raiz do projeto).
#
# A "rodada atual" e a sintese mais recente (pela data da netlist, que nao
# muda quando o STA ou o Formality criam pastas dentro dela) e, se ela ja
# passou pelo ECO, o eco.* mais recente dessa sintese. Assim, logo depois de
# uma sintese nova, os comandos usam a sintese nova, e nao o ECO da anterior.
rodada_base() { printf '%s\n' "${MINISOC_SYNOPSYS_OUT:-$root/build/synopsys/minisoc_top}"; }

# Pasta mais recente, no padrao $1, que contem o arquivo $2 (vazio se nenhuma).
mais_recente_com() {
  local f
  f=$(ls -1td $1/$2 2>/dev/null | head -n 1)
  [[ -z $f ]] || dirname "$f"
}

ultima_sintese() { mais_recente_com "$(rodada_base)/synth.*" minisoc_top.v; }

ultima_rodada() {
  local s e
  s=$(ultima_sintese)
  [[ -n $s ]] || return 0
  e=$(mais_recente_com "$s/eco.*" minisoc_top.v)
  printf '%s\n' "${e:-$s}"
}

# Sub-rodada mais recente ($2 = equiv, diag_rtl, diag_netlist ou sta) dentro
# da rodada $1.
ultima_sub() {
  [[ -n $1 ]] || return 0
  case $2 in
    sta) ls -1td "$1"/sta.* 2>/dev/null | head -n 1 ;;
    *) mais_recente_com "$1/$2.*" equivalence.log ;;
  esac
}
