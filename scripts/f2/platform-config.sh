# [boom-ustt] The FireSim PLATFORM_CONFIG for each Chipyard config on F2 (#64).
# Sourced by scripts/f2/gen-rtl.sh and scripts/f2/build-afis.sh, so both name
# the same cl_<quintuplet> directory.
#
# Every image shares the memory model (FRFCFS16GBQuadRankLLC4MB), synthesized
# assertions and the 50 MHz clock. Impede-table configs also get WithAutoCounter,
# which counts the impede full-stall cover in BoomCore on the host side. It
# doesn't change target timing, so cycle counts stay comparable across images.

F2_BASE_PLATFORM_CONFIG=WithSynthAsserts_WithAutoILA_FRFCFS16GBQuadRankLLC4MB_BaseF2Config

# platform_config <ChipyardConfig>
platform_config() {
  case $1 in
    *USTT*Config|*STTImpede*Config) echo "WithAutoCounter_$F2_BASE_PLATFORM_CONFIG" ;;
    *) echo "$F2_BASE_PLATFORM_CONFIG" ;;
  esac
}

# autocounter_modules <ChipyardConfig>: modules whose covers become AutoCounters, one per line
autocounter_modules() {
  case $(platform_config "$1") in
    WithAutoCounter_*) echo BoomCore ;;
  esac
}
