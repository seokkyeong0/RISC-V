# Out-of-context synthesis of each peripheral for the Zybo Z7-20.
#   vivado -mode batch -source scripts/vivado_check.tcl
# Expect ahb_sram to use 4 RAMB36 and no block to infer latches.
set root [file normalize [file join [file dirname [info script]] ..]]
foreach top {ahb_sram ahb_gpio ahb_timer ahb_uart} {
    create_project -in_memory -part xc7z020clg400-1
    read_verilog [glob $root/rtl/*.v]
    synth_design -top $top -part xc7z020clg400-1 -mode out_of_context
    create_clock -name HCLK -period 10.000 [get_ports HCLK]
    file mkdir $root/build/vivado
    report_utilization    -file $root/build/vivado/${top}_util.rpt
    report_timing_summary -file $root/build/vivado/${top}_timing.rpt
    close_project
}
