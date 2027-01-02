# Synthesis, implementation and bitstream for the Zybo Z7-20.
#   vivado -mode batch -source scripts/build_zybo.tcl
# To build another program into the instruction memory, set imem_hex first:
#   set imem_hex sw/irq_demo.hex       (default: sw/imem_init.hex)
# Results go to build/vivado/zybo. Stops before the bitstream if timing fails.
set root [file normalize [file join [file dirname [info script]] ..]]
set out  $root/build/vivado/zybo
file mkdir $out
# imem.v opens "imem_init.hex" relative to the working directory
if {![info exists imem_hex]} { set imem_hex sw/imem_init.hex }
file copy -force [file join $root $imem_hex] $out/imem_init.hex
puts "Instruction memory: $imem_hex"
cd $out

create_project -in_memory -part xc7z020clg400-1
read_verilog [glob $root/rtl/*.v]
read_xdc $root/constraints/zybo_z7_20.xdc
synth_design -top zybo_z7_top -part xc7z020clg400-1
report_utilization -hierarchical -file synth_util.rpt
opt_design
place_design
phys_opt_design
route_design
if {[get_property SLACK [get_timing_paths -setup]] < 0} {
    phys_opt_design -directive AggressiveExplore
}
write_checkpoint -force routed.dcp
report_utilization    -file util.rpt
report_timing_summary -file timing.rpt
report_drc            -file drc.rpt
report_cdc            -file cdc.rpt

set wns [get_property SLACK [get_timing_paths -setup]]
set whs [get_property SLACK [get_timing_paths -hold]]
puts "WNS = $wns ns, WHS = $whs ns"
if {$wns < 0 || $whs < 0} {
    # One line per failing path: slack, logic levels, start point, end point
    foreach type {setup hold} {
        foreach p [get_timing_paths -$type -max_paths 10 -slack_lesser_than 0] {
            puts "$type  [get_property SLACK $p]  [get_property LOGIC_LEVELS $p]  [get_property STARTPOINT_PIN $p] -> [get_property ENDPOINT_PIN $p]"
        }
    }
    error "timing not met, see $out/timing.rpt"
}
write_bitstream -force zybo_z7_top.bit
puts "Bitstream: $out/zybo_z7_top.bit"
