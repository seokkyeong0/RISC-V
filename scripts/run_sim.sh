#!/usr/bin/env bash
# Run the peripheral testbenches. Usage: scripts/run_sim.sh [iverilog|verilator] [block ...]
set -euo pipefail
cd "$(dirname "$0")/.."
sim=${1:-iverilog}; shift || true
blocks=("$@"); [ ${#blocks[@]} -gt 0 ] || blocks=(ahb_sram ahb_gpio ahb_timer ahb_uart)
rtl="rtl/ahb_lite_slave_if.v rtl/ahb_sram.v rtl/ahb_gpio.v rtl/ahb_timer.v
     rtl/uart_fifo.v rtl/uart_tx.v rtl/uart_rx.v rtl/ahb_uart.v"
out=build/$sim; mkdir -p "$out"; rc=0
for b in "${blocks[@]}"; do
    case $sim in
        iverilog)
            iverilog -g2012 -Wall -Wno-timescale -Itb -s "tb_$b" -o "$out/$b.vvp" \
                $rtl tb/ahb_lite_bfm.sv "tb/tb_$b.sv"
            run=(vvp -n "$out/$b.vvp") ;;
        verilator)
            verilator --binary --timing --assert -Wno-fatal -Wno-lint -Wno-style -Itb \
                --top-module "tb_$b" --Mdir "$out/$b" $rtl tb/ahb_lite_bfm.sv "tb/tb_$b.sv" \
                > "$out/$b.log" 2>&1 || { cat "$out/$b.log"; exit 1; }
            run=("$out/$b/Vtb_$b") ;;
        *) echo "unknown simulator: $sim"; exit 2 ;;
    esac
    log=$("${run[@]}"); echo "$log" | grep -v '^- ' | tail -20
    grep -q '^PASS' <<<"$log" || rc=1
done
exit $rc
