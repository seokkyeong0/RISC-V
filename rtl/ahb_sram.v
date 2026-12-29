// AHB-Lite SRAM (data memory). Zero wait states, byte/halfword/word writes.
// Simple dual-port Block RAM: writes happen in the data phase, reads are
// launched in the address phase. When a read address phase overlaps the data
// phase of a write to the same word, the written bytes are forwarded.
`timescale 1ns / 1ps
module ahb_sram #(
    parameter ADDR_W    = 14,   // log2(size in bytes), 14 = 16 KB
    parameter INIT_FILE = ""    // optional $readmemh file, one 32-bit word per line
) (
    input  wire        HCLK,
    input  wire        HRESETn,
    input  wire        HSEL,
    input  wire [31:0] HADDR,
    input  wire [1:0]  HTRANS,
    input  wire        HWRITE,
    input  wire [2:0]  HSIZE,
    input  wire [31:0] HWDATA,
    input  wire        HREADY,
    output wire        HREADYOUT,
    output wire [31:0] HRDATA,
    output wire        HRESP
);
    localparam WORDS = 1 << (ADDR_W - 2);

    wire              ap_read, wr_en;
    wire [ADDR_W-3:0] wr_addr;
    wire [3:0]        byte_en;
    wire [ADDR_W-3:0] rd_addr = HADDR[ADDR_W-1:2];
    wire [3:0]        we      = byte_en & {4{wr_en}};

    ahb_lite_slave_if #(.ADDR_W(ADDR_W)) u_if (
        .HCLK(HCLK), .HRESETn(HRESETn), .HSEL(HSEL), .HADDR(HADDR),
        .HTRANS(HTRANS), .HWRITE(HWRITE), .HSIZE(HSIZE), .HREADY(HREADY),
        .HREADYOUT(HREADYOUT), .HRESP(HRESP),
        .ap_read(ap_read), .wr_en(wr_en), .rd_en(),
        .word_addr(wr_addr), .byte_en(byte_en)
    );

    (* ram_style = "block" *) reg [31:0] mem [0:WORDS-1];
    reg [31:0] mem_q;

    initial if (INIT_FILE != "") $readmemh(INIT_FILE, mem);

    // Block RAM template: no reset on the array or its output register.
    integer i;
    always @(posedge HCLK) begin
        for (i = 0; i < 4; i = i + 1)
            if (we[i]) mem[wr_addr][i*8 +: 8] <= HWDATA[i*8 +: 8];
        if (ap_read) mem_q <= mem[rd_addr];
    end

    // Write-to-read forwarding, per byte lane.
    reg [3:0]  fwd_en;
    reg [31:0] fwd_data;
    always @(posedge HCLK or negedge HRESETn) begin
        if (!HRESETn) begin
            fwd_en   <= 4'b0000;
            fwd_data <= 32'd0;
        end else if (ap_read) begin
            fwd_en   <= (wr_addr == rd_addr) ? we : 4'b0000;
            fwd_data <= HWDATA;
        end
    end

    genvar g;
    generate
        for (g = 0; g < 4; g = g + 1) begin : g_rdata
            assign HRDATA[g*8 +: 8] = fwd_en[g] ? fwd_data[g*8 +: 8] : mem_q[g*8 +: 8];
        end
    endgenerate
endmodule
