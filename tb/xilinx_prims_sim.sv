// Behavioural stand-ins for simulators without the Xilinx library.
// Do not add this file to a Vivado project: Vivado has the real primitives.
`timescale 1ns / 1ps
module BUFG (input wire I, output wire O);
    assign O = I;
endmodule

module MMCME2_BASE #(
    parameter real CLKIN1_PERIOD = 0.0, CLKFBOUT_MULT_F = 5.0, CLKOUT0_DIVIDE_F = 1.0,
    parameter int  DIVCLK_DIVIDE = 1
) (
    input  wire  CLKIN1, CLKFBIN, RST, PWRDWN,
    output wire  CLKFBOUT, CLKFBOUTB, CLKOUT0B, CLKOUT1, CLKOUT1B, CLKOUT2, CLKOUT2B,
    output wire  CLKOUT3, CLKOUT3B, CLKOUT4, CLKOUT5, CLKOUT6,
    output logic CLKOUT0, LOCKED
);
    assign {CLKFBOUT, CLKFBOUTB, CLKOUT0B, CLKOUT1, CLKOUT1B, CLKOUT2, CLKOUT2B,
            CLKOUT3, CLKOUT3B, CLKOUT4, CLKOUT5, CLKOUT6} = '0;
    realtime t0, per;
    real vco_mhz;
    initial begin
        CLKOUT0 = 0; LOCKED = 0;
        repeat (4) @(posedge CLKIN1);
        t0 = $realtime; @(posedge CLKIN1); per = $realtime - t0;   // measured, not the parameter
        vco_mhz = 1000.0 / per * CLKFBOUT_MULT_F / DIVCLK_DIVIDE;
        if (vco_mhz < 600.0 || vco_mhz > 1200.0) begin             // DS187, speed grade -1
            $display("FAIL MMCM VCO %0f MHz out of range", vco_mhz); $finish;
        end
        if (per - CLKIN1_PERIOD > 0.01 || CLKIN1_PERIOD - per > 0.01) begin
            $display("FAIL CLKIN1_PERIOD does not match the input clock"); $finish;
        end
        fork
            forever #(per * DIVCLK_DIVIDE * CLKOUT0_DIVIDE_F / CLKFBOUT_MULT_F / 2.0) CLKOUT0 = ~CLKOUT0;
            begin repeat (50) @(posedge CLKIN1); LOCKED = 1; end
        join
    end
endmodule
