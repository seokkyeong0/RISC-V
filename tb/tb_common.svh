// Clock, reset, bus wires and BFM shared by the peripheral testbenches.
    logic        HCLK = 1'b0, HRESETn = 1'b0;
    logic        HSEL, HWRITE, HREADY, HREADYOUT, HRESP;
    logic [31:0] HADDR, HWDATA, HRDATA;
    logic [1:0]  HTRANS;
    logic [2:0]  HSIZE;

    always #5 HCLK = ~HCLK;     // 100 MHz

    ahb_lite_bfm bfm (.*);

    task automatic reset_dut();
        HRESETn <= 1'b0;
        repeat (5) @(posedge HCLK);
        HRESETn <= 1'b1;
        repeat (2) @(posedge HCLK);
    endtask

    initial begin
        #20ms;
        $display("FAIL timeout");
        $finish;
    end
