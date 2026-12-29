#!/bin/sh
# Whole-SoC simulation on the Zybo top. Usage: scripts/sim_soc.sh [iverilog|verilator]
# Vivado: add rtl/*.v and tb/tb_zybo_z7_top.sv (not tb/xilinx_prims_sim.sv), see docs/soc_top.md.
set -e
cd "$(dirname "$0")/.."
sim=${1:-iverilog}; out=build/soc/$sim; mkdir -p "$out"
src="rtl/*.v tb/xilinx_prims_sim.sv tb/tb_zybo_z7_top.sv"
case $sim in
iverilog)  iverilog -g2012 -s tb_zybo_z7_top -o "$out/sim" $src; vvp -n "$out/sim" > "$out/log" ;;
verilator) verilator --binary --timing -O3 -Wno-fatal -Wno-lint -Wno-style --top-module tb_zybo_z7_top \
               --Mdir "$out" $src > "$out/build.log" 2>&1 || { cat "$out/build.log"; exit 1; }
           "$out/Vtb_zybo_z7_top" > "$out/log" ;;
*)         echo "unknown simulator: $sim"; exit 2 ;;
esac
cat "$out/log"
grep -q "RESULT: PASS" "$out/log"
