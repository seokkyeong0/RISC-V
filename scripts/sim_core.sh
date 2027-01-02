#!/bin/sh
# Usage: scripts/sim_core.sh [iverilog|verilator|prog|bus] [+SEEDS=n] [+SEED=n] [+DUMP]
#   iverilog, verilator : core testbench (default: iverilog)
#   prog                : compiled C program on core + imem.v
#   bus                 : the same on core + imem.v + AHB-Lite bus + SRAM
set -e
cd "$(dirname "$0")/.."
mode=${1:-iverilog}; [ $# -gt 0 ] && shift
out=$(mktemp -d); trap 'rm -rf "$out"' EXIT
case $mode in
verilator)
    verilator --binary --timing -Wno-fatal -Wno-WIDTH --top-module tb_rv32i_core \
        -Mdir "$out/v" tb/tb_rv32i_core.sv rtl/rv32i_*.v > "$out/build.log" 2>&1 ||
        { cat "$out/build.log"; exit 1; }
    # Verilator takes the seed of $urandom from its own plusarg
    for a in "$@"; do case $a in +SEED=*) set -- "$@" "+verilator+seed+${a#+SEED=}" ;; esac; done
    "$out/v/Vtb_rv32i_core" "$@" > "$out/run.log" || true ;;
*)
    case $mode in
    iverilog) src="tb/tb_rv32i_core.sv" ;;
    prog)     src="tb/tb_core_prog.sv rtl/imem.v" ;;
    bus)      src="tb/tb_core_bus_smoke.sv rtl/imem.v rtl/ahb_*.v rtl/uart_*.v" ;;
    *)        echo "unknown mode: $mode"; exit 2 ;;
    esac
    iverilog -g2012 -o "$out/sim.vvp" $src rtl/rv32i_*.v
    vvp "$out/sim.vvp" "$@" > "$out/run.log" || true ;;
esac
cat "$out/run.log"
grep -q "RESULT: PASS" "$out/run.log"
