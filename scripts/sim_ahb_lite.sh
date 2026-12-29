#!/bin/sh
# 사용법: scripts/sim_ahb_lite.sh [icarus|verilator|xsim]   (기본값 icarus)
set -e
cd "$(dirname "$0")/.."
B=build/ahb_lite/${1:-icarus}; mkdir -p "$B"
RTL="rtl/ahb_lite_bus.v rtl/ahb_dmem_adapter.v rtl/ahb_master_bridge.v rtl/ahb_lite_interconnect.v
     rtl/ahb_decoder.v rtl/ahb_resp_mux.v rtl/ahb_default_slave.v"
TB="tb/ahb_slave_model.sv tb/ahb_protocol_checker.sv tb/bus_test.sv tb/tb_ahb_lite.sv"
case "${1:-icarus}" in
  icarus)    iverilog -g2012 -s tb_ahb_lite -o "$B/sim" $RTL $TB && vvp "$B/sim" | tee "$B/log" ;;
  verilator) verilator --binary --timing --assert -Wno-fatal -Wno-WIDTH --top-module tb_ahb_lite \
               --Mdir "$B" $RTL $TB > "$B/compile.log" 2>&1 && "$B/Vtb_ahb_lite" | tee "$B/log" ;;
  xsim)      R=$(pwd); cd "$B"
             xvlog $(for f in $RTL; do echo "$R/$f"; done)
             xvlog -sv $(for f in $TB; do echo "$R/$f"; done)
             xelab tb_ahb_lite -s sim && xsim sim -R | tee log; cd "$R" ;;
esac
grep -q "RESULT: PASS" "$B/log"
