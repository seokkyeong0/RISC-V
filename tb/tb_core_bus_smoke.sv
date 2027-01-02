// rv32i_core + imem + ahb_lite_bus + ahb_sram running sw/prog.hex.
// GPIO/Timer/UART slots are tied off; unmapped accesses are covered by the
// bus testbench.
`timescale 1ns / 1ps
module tb_core_bus_smoke;
    localparam logic [31:0] EXPECTED = 32'h77b7b486;    // same as tb_core_prog
    logic clk = 0, rst_n = 0;
    always #5 clk = ~clk;
    wire imem_en, dmem_req, dmem_we, dmem_ready, dmem_err, halted;
    wire [31:0] imem_addr, imem_rdata, dmem_addr, dmem_wdata, dmem_rdata, trap_pc;
    wire [1:0] dmem_size;  wire [3:0] trap_cause;
    wire [31:0] HADDR, HWDATA, HRDATA;
    wire [1:0] HTRANS;  wire [2:0] HSIZE;
    wire HWRITE, HREADY, HSEL, HREADYOUT, HRESP;

    rv32i_core dut (.clk, .rst_n, .imem_en, .imem_addr, .imem_rdata,
        .dmem_req, .dmem_we, .dmem_size, .dmem_addr, .dmem_wdata,
        .dmem_rdata, .dmem_ready, .dmem_err, .irq_timer(1'b0), .irq_external(1'b0),
        .halted, .trap_cause, .trap_pc);
    imem #(.INIT_FILE("sw/prog.hex")) u_imem (.clk, .imem_en, .imem_addr, .imem_rdata);
    ahb_lite_bus u_bus (.HCLK(clk), .HRESETn(rst_n),
        .dmem_req, .dmem_we, .dmem_size, .dmem_addr, .dmem_wdata,
        .dmem_rdata, .dmem_ready, .dmem_err,
        .HADDR, .HTRANS, .HWRITE, .HSIZE, .HBURST(), .HPROT(), .HMASTLOCK(), .HWDATA, .HREADY,
        .HSEL_SRAM(HSEL), .HREADYOUT_SRAM(HREADYOUT), .HRESP_SRAM(HRESP), .HRDATA_SRAM(HRDATA),
        .HSEL_GPIO(),  .HREADYOUT_GPIO(1'b1),  .HRESP_GPIO(1'b0),  .HRDATA_GPIO(32'b0),
        .HSEL_TIMER(), .HREADYOUT_TIMER(1'b1), .HRESP_TIMER(1'b0), .HRDATA_TIMER(32'b0),
        .HSEL_UART(),  .HREADYOUT_UART(1'b1),  .HRESP_UART(1'b0),  .HRDATA_UART(32'b0));
    ahb_sram u_sram (.HCLK(clk), .HRESETn(rst_n), .HSEL, .HADDR, .HTRANS, .HWRITE, .HSIZE,
        .HWDATA, .HREADY, .HREADYOUT, .HRDATA, .HRESP);

    int cycles = 0;
    always @(posedge clk) cycles <= rst_n ? cycles + 1 : 0;
    initial begin
        repeat (3) @(negedge clk);
        rst_n = 1;
        for (int n = 0; n < 1000000 && !halted; n++) @(negedge clk);
        $display("bus smoke: cycles %0d, cause %0d, a0 %08x (expected %08x)",
                 cycles, trap_cause, dut.u_regfile.mem[10], EXPECTED);
        if (halted && trap_cause == 3 && dut.u_regfile.mem[10] === EXPECTED) $display("RESULT: PASS");
        else $display("RESULT: FAIL");
        $finish;
    end
endmodule
