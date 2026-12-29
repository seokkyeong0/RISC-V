## Zybo Z7-20 (xc7z020clg400-1), top = zybo_z7_top
## Pin numbers are from Digilent's Zybo-Z7-Master.xdc:
##   https://github.com/Digilent/digilent-xdc/blob/master/Zybo-Z7-Master.xdc

## 125 MHz clock from the Ethernet PHY. The 100 MHz MMCM output clock is derived automatically.
set_property -dict { PACKAGE_PIN K17   IOSTANDARD LVCMOS33 } [get_ports { sysclk }]; #IO_L12P_T1_MRCC_35 Sch=sysclk
create_clock -add -name sys_clk_pin -period 8.00 -waveform {0 4} [get_ports { sysclk }];

## Switches
set_property -dict { PACKAGE_PIN G15   IOSTANDARD LVCMOS33 } [get_ports { sw[0] }]; #Sch=sw[0]
set_property -dict { PACKAGE_PIN P15   IOSTANDARD LVCMOS33 } [get_ports { sw[1] }]; #Sch=sw[1]
set_property -dict { PACKAGE_PIN W13   IOSTANDARD LVCMOS33 } [get_ports { sw[2] }]; #Sch=sw[2]
set_property -dict { PACKAGE_PIN T16   IOSTANDARD LVCMOS33 } [get_ports { sw[3] }]; #Sch=sw[3]

## Buttons (btn[0] = SoC reset)
set_property -dict { PACKAGE_PIN K18   IOSTANDARD LVCMOS33 } [get_ports { btn[0] }]; #Sch=btn[0]
set_property -dict { PACKAGE_PIN P16   IOSTANDARD LVCMOS33 } [get_ports { btn[1] }]; #Sch=btn[1]
set_property -dict { PACKAGE_PIN K19   IOSTANDARD LVCMOS33 } [get_ports { btn[2] }]; #Sch=btn[2]
set_property -dict { PACKAGE_PIN Y16   IOSTANDARD LVCMOS33 } [get_ports { btn[3] }]; #Sch=btn[3]

## LEDs
set_property -dict { PACKAGE_PIN M14   IOSTANDARD LVCMOS33 } [get_ports { led[0] }]; #Sch=led[0]
set_property -dict { PACKAGE_PIN M15   IOSTANDARD LVCMOS33 } [get_ports { led[1] }]; #Sch=led[1]
set_property -dict { PACKAGE_PIN G14   IOSTANDARD LVCMOS33 } [get_ports { led[2] }]; #Sch=led[2]
set_property -dict { PACKAGE_PIN D18   IOSTANDARD LVCMOS33 } [get_ports { led[3] }]; #Sch=led[3]

## RGB LED 6, red (core halted)
set_property -dict { PACKAGE_PIN V16   IOSTANDARD LVCMOS33 } [get_ports { led6_r }]; #Sch=led6_r

## UART on Pmod JE. Pin order matches a Digilent Pmod USBUART plugged into the top row (JE1-JE6).
## The on-board USB-UART is wired to PS MIO 48/49 and cannot be constrained from the PL.
set_property -dict { PACKAGE_PIN W16   IOSTANDARD LVCMOS33 } [get_ports { uart_txd }]; #Sch=je[2]
set_property -dict { PACKAGE_PIN J15   IOSTANDARD LVCMOS33   PULLUP true } [get_ports { uart_rxd }]; #Sch=je[3], pull-up = idle when nothing is plugged in

## Ethernet PHY reset, driven high because the PHY supplies sysclk
set_property -dict { PACKAGE_PIN E17   IOSTANDARD LVCMOS33 } [get_ports { eth_rst_b }]; #Sch=eth_rst_b

## Asynchronous pins: inputs go through synchronizers (or the async reset), outputs have no receiving clock
set_false_path -from [get_ports { sw[*] btn[*] uart_rxd }]
set_false_path -to   [get_ports { led[*] led6_r uart_txd eth_rst_b }]
