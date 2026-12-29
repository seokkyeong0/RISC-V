`timescale 1ns / 1ps
module tb_ahb_timer;
`include "tb_common.svh"
    localparam logic [31:0] BASE = 32'h4000_1000,
        CTRL = BASE, PSC = BASE + 4, CMP = BASE + 8, CNT = BASE + 12, STAT = BASE + 16;

    logic irq;
    ahb_timer dut (.*);

    int cyc = 0;
    always @(posedge HCLK) cyc <= cyc + 1;

    // Cycles between consecutive match events, measured on the pin with W1C.
    task automatic measure_period(int psc, int cmp);
        int t0, t1;
        bfm.write(CTRL, 0);
        bfm.write(STAT, 1);
        bfm.write(PSC, psc);
        bfm.write(CMP, cmp);
        bfm.write(CNT, 0);
        bfm.write(CTRL, 32'h7);
        @(posedge irq); #1 t0 = cyc;
        bfm.write(STAT, 1);
        @(posedge irq); #1 t1 = cyc;
        bfm.check($sformatf("period psc=%0d cmp=%0d", psc, cmp), t1 - t0, (psc+1)*(cmp+1));
    endtask

    initial begin
        logic [31:0] a, b;
        int t0;
        reset_dut();

        bfm.read_check("reset CTRL", CTRL, 0);
        bfm.read_check("reset PSC",  PSC,  0);
        bfm.read_check("reset CMP",  CMP,  32'hFFFF_FFFF);
        bfm.read_check("reset CNT",  CNT,  0);
        bfm.read_check("reset STAT", STAT, 0);

        bfm.write(PSC, 32'hFFFF_1234); bfm.read_check("PSC 16 bits", PSC, 32'h1234);
        bfm.write(CMP, 32'h89AB_CDEF); bfm.read_check("CMP", CMP, 32'h89AB_CDEF);
        bfm.write(CMP + 2, 32'h55, bfm.BYTE); bfm.read_check("CMP byte", CMP, 32'h8955_CDEF);
        bfm.write(CNT, 32'h1111_2222); bfm.read_check("CNT holds while disabled", CNT, 32'h1111_2222);
        bfm.write(CTRL, 32'hFFFF_FFFE); bfm.read_check("CTRL bits", CTRL, 32'h6);
        bfm.write(CTRL + 1, 32'h01, bfm.BYTE); bfm.read_check("CTRL other lane", CTRL, 32'h6);
        bfm.read_check("unmapped", BASE + 32'h20, 0);

        // Free running: two reads k cycles apart differ by k.
        bfm.write(PSC, 0); bfm.write(CMP, 32'hFFFF_FFFF); bfm.write(CNT, 32'hFFFF_FFFF - 5000);
        bfm.write(CTRL, 32'h1);
        bfm.read(CNT, a); t0 = cyc;
        repeat (37) @(posedge HCLK);
        bfm.read(CNT, b);
        bfm.check("count rate", b - a, cyc - t0);

        // One-shot: exact latency from enable, stops, single match.
        bfm.write(CTRL, 0); bfm.write(CMP, 9); bfm.write(CNT, 0); bfm.write(PSC, 3);
        bfm.write(CTRL, 32'h5); t0 = cyc;
        @(posedge irq); #1;
        bfm.check("one-shot latency", cyc - t0, (3+1)*(9+1));
        bfm.read_check("one-shot disabled itself", CTRL, 32'h4);
        bfm.read_check("one-shot CNT", CNT, 0);
        bfm.read_check("MATCH", STAT, 1);
        bfm.write(STAT, 0); bfm.read_check("write 0 keeps MATCH", STAT, 1);
        bfm.write(STAT, 1); bfm.read_check("W1C", STAT, 0);
        bfm.check("irq low", {31'd0, irq}, 0);
        repeat (100) @(posedge HCLK);
        bfm.read_check("no second match", STAT, 0);

        measure_period(0, 19);
        measure_period(4, 6);
        measure_period(99, 2);

        // IRQ masked: MATCH sets, pin stays low, enabling raises it.
        bfm.write(CTRL, 0); bfm.write(STAT, 1); bfm.write(PSC, 0);
        bfm.write(CMP, 3); bfm.write(CNT, 0); bfm.write(CTRL, 32'h1);
        repeat (20) @(posedge HCLK);
        bfm.check("masked irq", {31'd0, irq}, 0);
        bfm.read_check("masked MATCH", STAT, 1);
        bfm.write(CTRL, 32'h4);
        @(posedge HCLK);
        bfm.check("unmasked irq", {31'd0, irq}, 1);

        // Sweep a clear across a one-shot match. Up to and including the match
        // cycle itself the match must survive; one cycle later it is cleared.
        bfm.write(CTRL, 0); bfm.write(CMP, 9);
        for (int d = 0; d < 16; d++) begin
            bfm.write(STAT, 1);
            bfm.write(CNT, 0);
            bfm.write(CTRL, 32'h1); t0 = cyc;
            repeat (d) @(posedge HCLK);
            bfm.write(STAT, 1);
            a = (cyc - t0 <= 10) ? 1 : 0;
            repeat (12) @(posedge HCLK);
            bfm.read_check($sformatf("clear vs match, delay %0d", d), STAT, a);
        end

        bfm.finish_test("ahb_timer");
    end
endmodule
