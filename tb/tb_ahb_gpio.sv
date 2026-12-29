`timescale 1ns / 1ps
module tb_ahb_gpio;
`include "tb_common.svh"
    localparam int WIDTH = 16;
    localparam logic [31:0] BASE = 32'h4000_0000,
        IN = BASE, OUT = BASE + 4, DIR = BASE + 8,
        SET = BASE + 12, CLR = BASE + 16, TGL = BASE + 20;

    logic [WIDTH-1:0] gpio_i = '0, gpio_o, gpio_oe;
    ahb_gpio #(.WIDTH(WIDTH)) dut (.*);

    initial begin
        logic [31:0] d;
        logic [15:0] v;
        reset_dut();

        bfm.read_check("reset IN",  IN,  0);
        bfm.read_check("reset OUT", OUT, 0);
        bfm.read_check("reset DIR", DIR, 0);
        bfm.check("reset pins", {gpio_oe, gpio_o}, 0);

        bfm.write(DIR, 32'hFFFF_00FF);
        bfm.read_check("DIR upper bits read 0", DIR, 32'h0000_00FF);
        bfm.write(OUT, 32'h1234_A55A);
        bfm.read_check("OUT", OUT, 32'h0000_A55A);
        bfm.check("pins", {gpio_oe, gpio_o}, 32'h00FF_A55A);

        bfm.write(OUT + 1, 32'h3C, bfm.BYTE);
        bfm.read_check("byte write", OUT, 32'h0000_3C5A);
        bfm.write(OUT, 32'h0F0F, bfm.HALF);
        bfm.read_check("half write", OUT, 32'h0000_0F0F);

        bfm.write(SET, 32'h0000_F000); bfm.read_check("SET", OUT, 32'h0000_FF0F);
        bfm.write(CLR, 32'h0000_000F); bfm.read_check("CLR", OUT, 32'h0000_FF00);
        bfm.write(TGL, 32'h0000_0FF0); bfm.read_check("TGL", OUT, 32'h0000_F0F0);
        bfm.write(SET + 1, 32'h0F, bfm.BYTE);
        bfm.read_check("SET byte", OUT, 32'h0000_FFF0);
        bfm.read_check("SET reads 0", SET, 0);

        // Read-only and unmapped offsets
        bfm.write(IN, 32'hFFFF_FFFF);
        bfm.read_check("IN is read-only", IN, 0);
        bfm.write(BASE + 32'h40, 32'hFFFF_FFFF);
        bfm.read_check("unmapped", BASE + 32'h40, 0);
        bfm.read_check("OUT untouched", OUT, 32'h0000_FFF0);

        // TGL must act once for a stretched address phase and never for IDLE,
        // BUSY or another slave's transfer. One spurious toggle per run (or an
        // odd number, for the stretch), so that errors cannot cancel out.
        bfm.add(bfm.OTHER, 0, 0, bfm.WORD, 0, 3);
        bfm.add(bfm.MINE,  1, TGL, bfm.WORD, 32'h1);
        bfm.run();
        bfm.read_check("stretched TGL acts once", OUT, 32'h0000_FFF1);
        bfm.add(bfm.IDLE,  1, TGL, bfm.WORD, 32'h1);
        bfm.run();
        bfm.read_check("IDLE ignored", OUT, 32'h0000_FFF1);
        bfm.add(bfm.BUSY,  1, TGL, bfm.WORD, 32'h1);
        bfm.run();
        bfm.read_check("BUSY ignored", OUT, 32'h0000_FFF1);
        bfm.add(bfm.OTHER, 1, TGL, bfm.WORD, 32'h1);
        bfm.run();
        bfm.read_check("other slave ignored", OUT, 32'h0000_FFF1);

        // Asynchronous input: two-stage synchroniser latency, then value.
        for (int i = 0; i < 20; i++) begin
            v = ~gpio_i ^ 16'($urandom_range(255));   // always changes
            @(posedge HCLK); #3 gpio_i = v;      // off the clock edge
            @(posedge HCLK); #1;
            bfm.check("input not visible after 1 edge", {31'd0, dut.in_sync == v}, 0);
            @(posedge HCLK); #1;
            bfm.read_check("input", IN, {16'd0, v});
        end

        // Reset returns every pin to input.
        reset_dut();
        bfm.check("pins after reset", {gpio_oe, gpio_o}, 0);
        bfm.finish_test("ahb_gpio");
    end
endmodule
