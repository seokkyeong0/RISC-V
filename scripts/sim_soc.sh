#!/bin/sh
# Whole-SoC simulation on the Zybo top. Usage: scripts/sim_soc.sh [iverilog|verilator] [irq]
#   irq : interrupt demo (tb_soc_irq) instead of the default demo (tb_zybo_z7_top)
# Vivado: add rtl/*.v and the testbench (not tb/xilinx_prims_sim.sv), see docs/soc_top.md.
set -e
cd "$(dirname "$0")/.."
sim=${1:-iverilog}; tb=tb_zybo_z7_top; [ "$2" != irq ] || tb=tb_soc_irq
out=build/soc/$sim/$tb; mkdir -p "$out"
src="rtl/*.v tb/xilinx_prims_sim.sv tb/$tb.sv"
case $sim in
iverilog)  iverilog -g2012 -s $tb -o "$out/sim" $src; vvp -n "$out/sim" > "$out/log" ;;
verilator) verilator --binary --timing -O3 -Wno-fatal -Wno-lint -Wno-style --top-module $tb \
               --Mdir "$out" $src > "$out/build.log" 2>&1 || { cat "$out/build.log"; exit 1; }
           "$out/V$tb" > "$out/log" ;;
*)         echo "unknown simulator: $sim"; exit 2 ;;
esac
cat "$out/log"
grep -q "RESULT: PASS" "$out/log"
