// Self-checking testbench for imem.v
`timescale 1ns / 1ps

module tb_imem;
    localparam int AW    = 6;           // small memory: 64 words
    localparam int DEPTH = 1 << AW;
    localparam int NPROG = 12;
    localparam logic [31:0] NOP = 32'h0000_0013;

    logic        clk = 0;
    logic        en  = 0;
    logic [31:0] addr = 0;
    wire  [31:0] rdata;

    always #5 clk = ~clk;               // 100 MHz

    imem #(.ADDR_WIDTH(AW), .INIT_FILE("imem_test.hex")) dut (
        .clk(clk), .imem_en(en), .imem_addr(addr), .imem_rdata(rdata));

    // Same memory loaded from a 4-word file, to check the NOP fill
    wire [31:0] short_rdata;
    imem #(.ADDR_WIDTH(AW), .INIT_FILE("imem_short.hex")) u_short (
        .clk(clk), .imem_en(en), .imem_addr(addr), .imem_rdata(short_rdata));

    // ---- Minimal IF stage: shows how the core is expected to use imem ----
    logic        rst_n = 0, stall = 0, redirect = 0;
    logic [31:0] target = 0;
    logic [31:0] pc, id_pc;
    logic        id_valid;
    wire  [31:0] id_instr;

    always_ff @(posedge clk) begin
        if (!rst_n)          pc <= 32'h0;
        else if (redirect)   pc <= target;
        else if (!stall)     pc <= pc + 32'd4;

        if (!rst_n || redirect) id_valid <= 1'b0;
        else if (!stall)        id_valid <= 1'b1;

        if (!stall)          id_pc <= pc;
    end

    imem #(.ADDR_WIDTH(AW), .INIT_FILE("imem_test.hex")) u_if_imem (
        .clk(clk), .imem_en(!stall), .imem_addr(pc), .imem_rdata(id_instr));

    // ---- Expected contents, written independently of the hex file ----
    logic [31:0] exp [0:DEPTH-1];
    initial begin
        for (int i = 0; i < DEPTH; i++) exp[i] = NOP;
        exp[0]  = 32'h00500093; exp[1]  = 32'h00300113;
        exp[2]  = 32'h002081b3; exp[3]  = 32'h40208233;
        exp[4]  = 32'h0020f2b3; exp[5]  = 32'h0020e333;
        exp[6]  = 32'h00302023; exp[7]  = 32'h00002383;
        exp[8]  = 32'h00738463; exp[9]  = 32'hfff00413;
        exp[10] = 32'h123454b7; exp[11] = 32'h0000006f;
    end

    int checks = 0, errors = 0;
    task automatic check(input string name, input logic [31:0] got, input logic [31:0] want);
        checks++;
        if (got !== want) begin
            errors++;
            $display("FAIL %s: got %h, expected %h (t=%0t)", name, got, want, $time);
        end
    endtask

    // Inputs change on the falling edge; outputs are checked on the next one.
    task automatic read(input logic [31:0] a);
        en = 1; addr = a;
        @(negedge clk);
    endtask

    logic [31:0] held, last;

    initial begin
        @(negedge clk);

        // 1. Initialization: program words and NOP fill
        for (int i = 0; i < DEPTH; i++) begin
            read(i * 4);
            check("init", rdata, exp[i]);
            check("short file NOP fill", short_rdata, (i < 4) ? exp[i] : NOP);
        end
        $display("[1] initialization done");

        // 2. Latency: output must not change before the clock edge
        read(0);
        en = 1; addr = 32'd4;
        #1 check("latency: before edge", rdata, exp[0]);
        @(negedge clk);
        check("latency: after edge", rdata, exp[1]);
        // Back-to-back reads, new address every cycle
        for (int i = 0; i < NPROG; i++) begin
            read(i * 4);
            check("sequential", rdata, exp[i]);
        end
        $display("[2] latency and back-to-back reads done");

        // 3. Stall: output holds while address keeps changing, then resumes
        read(32'd8);
        held = exp[2];
        en = 0;
        for (int i = 0; i < 5; i++) begin
            addr = 32'd12 + i * 4;
            @(negedge clk);
            check("stall hold", rdata, held);
        end
        read(32'd12);
        check("stall resume", rdata, exp[3]);
        $display("[3] stall hold done");

        // 4. Addressing rules: byte offset ignored, out-of-range aliases
        read(32'd7);                 check("addr[1:0] ignored", rdata, exp[1]);
        read(DEPTH * 4 + 32'd8);     check("alias", rdata, exp[2]);
        $display("[4] addressing rules done");

        // 5. Random enable/address
        read(0);
        last = exp[0];
        for (int i = 0; i < 1000; i++) begin
            en   = $urandom_range(1);
            addr = $urandom_range(DEPTH - 1) * 4;
            if (en) last = exp[addr[AW+1:2]];
            @(negedge clk);
            check("random", rdata, last);
        end
        $display("[5] random enable/address done");

        // 6. IF stage usage: reset, stall, redirect (flush)
        check("IF reset valid", {31'b0, id_valid}, 0);
        rst_n = 1;
        for (int i = 0; i < 3; i++) begin
            @(negedge clk);
            check("IF valid", {31'b0, id_valid}, 1);
            check("IF pc",    id_pc, i * 4);
            check("IF instr", id_instr, exp[i]);
        end
        stall = 1;
        repeat (3) begin
            @(negedge clk);
            check("IF stall pc",    id_pc, 32'd8);
            check("IF stall instr", id_instr, exp[2]);
        end
        stall = 0;
        @(negedge clk);
        check("IF after stall pc",    id_pc, 32'd12);
        check("IF after stall instr", id_instr, exp[3]);
        redirect = 1; target = 32'h28;
        @(negedge clk);
        redirect = 0;
        check("IF flush valid", {31'b0, id_valid}, 0);
        @(negedge clk);
        check("IF target valid", {31'b0, id_valid}, 1);
        check("IF target pc",    id_pc, 32'h28);
        check("IF target instr", id_instr, exp[10]);
        // Redirect during a stall must not be lost
        stall = 1; redirect = 1; target = 32'h10;
        @(negedge clk);
        stall = 0; redirect = 0;
        check("IF stall+redirect valid", {31'b0, id_valid}, 0);
        @(negedge clk);
        check("IF stall+redirect pc",    id_pc, 32'h10);
        check("IF stall+redirect instr", id_instr, exp[4]);
        $display("[6] IF stage reset/stall/redirect done");

        if (errors == 0) $display("PASS: %0d checks, 0 errors", checks);
        else             $display("FAIL: %0d of %0d checks failed", errors, checks);
        $finish;
    end
endmodule
