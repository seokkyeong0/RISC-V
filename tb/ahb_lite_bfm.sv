// AHB-Lite single-master BFM used by every peripheral testbench.
// Queue transfers with add(), then run() issues them fully pipelined.
`timescale 1ns / 1ps
module ahb_lite_bfm #(
    parameter MAX_OPS = 1024
) (
    input  logic        HCLK,
    output logic        HSEL,
    output logic [31:0] HADDR,
    output logic [1:0]  HTRANS,
    output logic        HWRITE,
    output logic [2:0]  HSIZE,
    output logic [31:0] HWDATA,
    output logic        HREADY,
    input  logic        HREADYOUT,
    input  logic [31:0] HRDATA,
    input  logic        HRESP
);
    // MINE:  transfer to the DUT
    // OTHER: transfer to another slave that inserts op_wait wait states
    // IDLE/BUSY: HSEL high but no transfer; the DUT must ignore it
    localparam int MINE = 0, OTHER = 1, IDLE = 2, BUSY = 3;
    localparam logic [2:0] BYTE = 3'd0, HALF = 3'd1, WORD = 3'd2;

    int          op_kind [MAX_OPS];
    logic        op_wr   [MAX_OPS];
    logic [31:0] op_addr [MAX_OPS];
    logic [2:0]  op_size [MAX_OPS];
    logic [31:0] op_data [MAX_OPS];   // full bus lanes
    int          op_wait [MAX_OPS];
    logic [31:0] op_rd   [MAX_OPS];   // raw HRDATA
    int          n_ops = 0;

    int checks = 0, errors = 0;

    logic dp_mine = 1'b0;
    int   stall   = 0;
    assign HREADY = dp_mine ? HREADYOUT : (stall == 0);

    initial begin
        HSEL = 0; HADDR = 0; HTRANS = 0; HWRITE = 0; HSIZE = WORD; HWDATA = 0;
    end

    // Any DUT here is zero-wait and never signals ERROR.
    always @(posedge HCLK)
        if (HREADYOUT !== 1'b1 || HRESP !== 1'b0) begin
            errors++;
            $display("[%0t] ERROR HREADYOUT=%b HRESP=%b", $time, HREADYOUT, HRESP);
        end

    // The slave's response is sampled mid-cycle, where it is settled, so results
    // do not depend on how a simulator orders events at the clock edge.
    logic        ready_s = 1'b1;
    logic [31:0] rdata_s;
    always @(negedge HCLK) begin
        ready_s = HREADY;
        rdata_s = HRDATA;
    end

    function automatic void add(int kind, logic wr, logic [31:0] addr,
                                logic [2:0] size, logic [31:0] data, int waits = 0);
        op_kind[n_ops] = kind;
        op_wr[n_ops]   = wr;
        op_addr[n_ops] = addr;
        op_size[n_ops] = size;
        op_data[n_ops] = data;
        op_wait[n_ops] = waits;
        n_ops++;
    endfunction

    task automatic run();
        #1;
        for (int i = 0; i <= n_ops; i++) begin
            // Address phase of op i, data phase of op i-1.
            if (i < n_ops) begin
                HSEL   <= (op_kind[i] != OTHER);
                HTRANS <= (op_kind[i] == IDLE) ? 2'b00 :
                          (op_kind[i] == BUSY) ? 2'b01 : 2'b10;
                HADDR  <= op_addr[i];
                HWRITE <= op_wr[i];
                HSIZE  <= op_size[i];
            end else begin
                HSEL   <= 1'b0;
                HTRANS <= 2'b00;
            end
            if (i > 0) begin
                HWDATA  <= (op_kind[i-1] == MINE && op_wr[i-1]) ? op_data[i-1] : 32'hDEAD_BEEF;
                dp_mine <= (op_kind[i-1] == MINE);
                stall   <= (op_kind[i-1] == OTHER) ? op_wait[i-1] : 0;
            end
            do begin
                @(posedge HCLK);
                #1;     // drive away from the edge: no races in any simulator
                if (stall > 0) stall <= stall - 1;
            end while (!ready_s);
            if (i > 0) op_rd[i-1] = rdata_s;
        end
        dp_mine <= 1'b0;
        n_ops = 0;
    endtask

    // Single transfers; data is right-aligned and moved to/from its lane here.
    task automatic write(logic [31:0] addr, logic [31:0] data, logic [2:0] size = WORD);
        // Junk on the inactive lanes proves the DUT ignores them.
        logic [31:0] m = (size == BYTE) ? 32'hFF : (size == HALF) ? 32'hFFFF : 32'hFFFF_FFFF;
        add(MINE, 1'b1, addr, size,
            ((data & m) << (8*addr[1:0])) | (32'hA5A5_A5A5 & ~(m << (8*addr[1:0]))));
        run();
    endtask

    task automatic read(logic [31:0] addr, output logic [31:0] data, input logic [2:0] size = WORD);
        add(MINE, 1'b0, addr, size, 32'd0);
        run();
        data = op_rd[0] >> (8*addr[1:0]);
    endtask

    task automatic check(string what, logic [31:0] got, logic [31:0] exp);
        checks++;
        if (got !== exp) begin
            errors++;
            $display("[%0t] ERROR %s: got %h, expected %h", $time, what, got, exp);
        end
    endtask

    task automatic read_check(string what, logic [31:0] addr, logic [31:0] exp);
        logic [31:0] d;
        read(addr, d);
        check(what, d, exp);
    endtask

    task automatic finish_test(string name);
        if (errors == 0) $display("PASS %s: %0d checks", name, checks);
        else             $display("FAIL %s: %0d errors in %0d checks", name, errors, checks);
        $finish;
    endtask
endmodule
