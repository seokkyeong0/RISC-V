`timescale 1ns / 1ps
module tb_ahb_sram;
`include "tb_common.svh"
    localparam int          ADDR_W = 14;
    localparam logic [31:0] BASE   = 32'h2000_0000;
    localparam int          WORDS  = 1 << (ADDR_W - 2);

    ahb_sram #(.ADDR_W(ADDR_W)) dut (.*);

    logic [31:0] model [WORDS];
    logic [31:0] expect_rd [1024];

    // Queue one transfer and update the reference model in bus order.
    task automatic queue_op(int kind, logic wr, logic [31:0] off, logic [2:0] size,
                            logic [31:0] data, int waits);
        int slot = bfm.n_ops;
        int w    = int'(off >> 2);
        bfm.add(kind, wr, BASE + off, size, data, waits);
        expect_rd[slot] = model[w];
        if (kind == bfm.MINE && wr)
            for (int b = 0; b < 4; b++)
                if (b >= int'(off[1:0]) && b < int'(off[1:0]) + (1 << size))
                    model[w][b*8 +: 8] = data[b*8 +: 8];
    endtask

    task automatic run_and_check(string what);
        int n = bfm.n_ops;
        bfm.run();
        for (int i = 0; i < n; i++)
            if (bfm.op_kind[i] == bfm.MINE && !bfm.op_wr[i])
                bfm.check($sformatf("%s op %0d @%h", what, i, bfm.op_addr[i]),
                          bfm.op_rd[i], expect_rd[i]);
    endtask

    initial begin
        int k, s, kind;
        logic [31:0] off;
        reset_dut();

        // Whole array: write then read back, one 1024-beat pipelined run at a time.
        for (int p = 0; p < WORDS/1024; p++) begin
            for (int i = 0; i < 1024; i++)
                queue_op(bfm.MINE, 1, (p*1024 + i)*4, bfm.WORD, $urandom, 0);
            run_and_check("fill");
        end
        for (int p = 0; p < WORDS/1024; p++) begin
            for (int i = 0; i < 1024; i++)
                queue_op(bfm.MINE, 0, (p*1024 + i)*4, bfm.WORD, 0, 0);
            run_and_check("readback");
        end

        // Directed: back-to-back write then read of the same word, each size/lane.
        for (s = 0; s < 3; s++)
            for (int a = 0; a < 4; a += (1 << s)) begin
                queue_op(bfm.MINE, 1, 32'h40,     bfm.WORD, 32'h1122_3344, 0);
                queue_op(bfm.MINE, 1, 32'h40 + a, s[2:0],   32'hAABB_CCDD, 0);
                queue_op(bfm.MINE, 0, 32'h40,     bfm.WORD, 0, 0);   // forwarded
                queue_op(bfm.MINE, 0, 32'h40,     bfm.WORD, 0, 0);   // from the array
                run_and_check("raw");
            end

        // Write, then the read's address phase is stretched by another slave.
        queue_op(bfm.MINE,  1, 32'h80, bfm.WORD, 32'hCAFE_F00D, 0);
        queue_op(bfm.OTHER, 0, 32'h80, bfm.WORD, 0, 3);
        queue_op(bfm.MINE,  0, 32'h80, bfm.WORD, 0, 0);
        run_and_check("stall");

        // Right-aligned byte/halfword access through the single-transfer tasks.
        bfm.write(BASE + 32'h100, 32'h0000_0000);           model[64] = 0;
        bfm.write(BASE + 32'h103, 32'h0000_00EE, bfm.BYTE); model[64][31:24] = 8'hEE;
        bfm.write(BASE + 32'h100, 32'h0000_1234, bfm.HALF); model[64][15:0]  = 16'h1234;
        bfm.read_check("lanes", BASE + 32'h100, 32'hEE00_1234);

        // Random mix on 16 words so hazards are frequent.
        for (int r = 0; r < 40; r++) begin
            for (int i = 0; i < 1000; i++) begin
                k = $urandom_range(9);
                s = $urandom_range(2);
                off = $urandom_range(63);
                kind = (k < 7) ? bfm.MINE : (k == 7) ? bfm.OTHER :
                                     (k == 8) ? bfm.IDLE : bfm.BUSY;
                off = (off >> s) << s;
                queue_op(kind, 1'($urandom_range(1)), off, s[2:0], $urandom, $urandom_range(3));
            end
            run_and_check("random");
        end
        // Final state of the window, with no write in flight.
        for (int i = 0; i < 16; i++) queue_op(bfm.MINE, 0, i*4, bfm.WORD, 0, 0);
        run_and_check("final");

        bfm.finish_test("ahb_sram");
    end
endmodule
