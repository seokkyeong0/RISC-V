// AHB-Lite GPIO. Tri-state buffers belong in the top level:
//   pad = gpio_oe[i] ? gpio_o[i] : 1'bz;  gpio_i[i] = pad;
`timescale 1ns / 1ps
module ahb_gpio #(
    parameter WIDTH = 16        // 1..32
) (
    input  wire             HCLK,
    input  wire             HRESETn,
    input  wire             HSEL,
    input  wire [31:0]      HADDR,
    input  wire [1:0]       HTRANS,
    input  wire             HWRITE,
    input  wire [2:0]       HSIZE,
    input  wire [31:0]      HWDATA,
    input  wire             HREADY,
    output wire             HREADYOUT,
    output reg  [31:0]      HRDATA,
    output wire             HRESP,

    input  wire [WIDTH-1:0] gpio_i,    // asynchronous
    output wire [WIDTH-1:0] gpio_o,
    output wire [WIDTH-1:0] gpio_oe    // 1 = drive the pin
);
    localparam [9:0] A_IN = 10'd0, A_OUT = 10'd1, A_DIR = 10'd2,
                     A_SET = 10'd3, A_CLR = 10'd4, A_TGL = 10'd5;

    wire       wr_en, rd_en;
    wire [9:0] addr;
    wire [3:0] be;

    ahb_lite_slave_if #(.ADDR_W(12)) u_if (
        .HCLK(HCLK), .HRESETn(HRESETn), .HSEL(HSEL), .HADDR(HADDR),
        .HTRANS(HTRANS), .HWRITE(HWRITE), .HSIZE(HSIZE), .HREADY(HREADY),
        .HREADYOUT(HREADYOUT), .HRESP(HRESP),
        .ap_read(), .wr_en(wr_en), .rd_en(rd_en), .word_addr(addr), .byte_en(be)
    );

    (* ASYNC_REG = "TRUE" *) reg [WIDTH-1:0] in_meta, in_sync;
    reg [WIDTH-1:0] out_q, dir_q;

    wire [31:0]      be_mask = {{8{be[3]}}, {8{be[2]}}, {8{be[1]}}, {8{be[0]}}};
    wire [WIDTH-1:0] mask    = be_mask[WIDTH-1:0];
    wire [WIDTH-1:0] wdata   = HWDATA[WIDTH-1:0];
    wire [WIDTH-1:0] bits    = wdata & mask;

    always @(posedge HCLK or negedge HRESETn) begin
        if (!HRESETn) begin
            in_meta <= {WIDTH{1'b0}};
            in_sync <= {WIDTH{1'b0}};
            out_q   <= {WIDTH{1'b0}};
            dir_q   <= {WIDTH{1'b0}};   // all inputs out of reset
        end else begin
            in_meta <= gpio_i;
            in_sync <= in_meta;
            if (wr_en) begin
                case (addr)
                    A_OUT:   out_q <= (out_q & ~mask) | bits;
                    A_DIR:   dir_q <= (dir_q & ~mask) | bits;
                    A_SET:   out_q <= out_q | bits;
                    A_CLR:   out_q <= out_q & ~bits;
                    A_TGL:   out_q <= out_q ^ bits;
                    default: ;
                endcase
            end
        end
    end

    always @* begin
        HRDATA = 32'd0;
        if (rd_en) begin
            case (addr)
                A_IN:    HRDATA[WIDTH-1:0] = in_sync;
                A_OUT:   HRDATA[WIDTH-1:0] = out_q;
                A_DIR:   HRDATA[WIDTH-1:0] = dir_q;
                default: ;
            endcase
        end
    end

    assign gpio_o  = out_q;
    assign gpio_oe = dir_q;
endmodule
