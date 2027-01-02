// Runs sw/prog.hex (C compiled with clang -march=rv32i) on rv32i_core + imem.v
// and compares the returned signature with the value computed on the host.
`timescale 1ns / 1ps
module tb_core_prog;
    localparam logic [31:0] EXPECTED = 32'h77b7b486;
    logic clk = 0, rst_n = 0;
    always #5 clk = ~clk;
    wire imem_en, dmem_req, dmem_we, halted;
    wire [31:0] imem_addr, imem_rdata, dmem_addr, dmem_wdata, trap_pc;
    wire [1:0] dmem_size;  wire [3:0] trap_cause;
    logic [31:0] ram [0:1023];
    int waits = 0, cnt = 0, errors = 0, cycles = 0;

    wire ready = dmem_req && cnt == 0;
    rv32i_core dut (.clk, .rst_n, .imem_en, .imem_addr, .imem_rdata,
        .dmem_req, .dmem_we, .dmem_size, .dmem_addr, .dmem_wdata,
        .dmem_rdata(ready ? ram[dmem_addr[11:2]] : 32'hDEAD_BEEF),
        .dmem_ready(ready), .dmem_err(dmem_addr[31:12] != 20'h2_0000),
        .irq_timer(1'b0), .irq_external(1'b0),
        .halted, .trap_cause, .trap_pc);
    imem #(.INIT_FILE("sw/prog.hex")) u_imem (.clk, .imem_en, .imem_addr, .imem_rdata);

    wire [3:0] be = dmem_size == 0 ? 4'b0001 << dmem_addr[1:0] :
                    dmem_size == 1 ? 4'b0011 << dmem_addr[1:0] : 4'b1111;
    always @(posedge clk) begin
        cycles <= rst_n ? cycles + 1 : 0;
        if (!rst_n || ready) cnt <= waits;
        else if (dmem_req)   cnt <= cnt - 1;
        if (ready && dmem_we)
            for (int k = 0; k < 4; k++)
                if (be[k]) ram[dmem_addr[11:2]][8*k +: 8] <= dmem_wdata[8*k +: 8];
    end

    initial begin
        for (int w = 0; w < 3; w++) begin
            @(negedge clk) rst_n = 0;  waits = w;
            repeat (3) @(negedge clk);
            rst_n = 1;
            for (int n = 0; n < 1000000 && !halted; n++) @(negedge clk);
            $display("prog: waits %0d, cycles %0d, cause %0d, a0 %08x (expected %08x)",
                     w, cycles, trap_cause, dut.u_regfile.mem[10], EXPECTED);
            if (!halted || trap_cause != 3 || dut.u_regfile.mem[10] !== EXPECTED) errors++;
        end
        if (errors == 0) $display("RESULT: PASS"); else $display("RESULT: FAIL");
        $finish;
    end
endmodule
