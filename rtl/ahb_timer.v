// AHB-Lite 32-bit up-counting timer with 16-bit prescaler, one-shot or periodic.
// Match period = (PRESCALE + 1) * (COMPARE + 1) HCLK cycles.
`timescale 1ns / 1ps
module ahb_timer (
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
    output reg  [31:0] HRDATA,
    output wire        HRESP,

    output wire        irq         // level, high while MATCH & IRQ_EN
);
    localparam [9:0] A_CTRL = 10'd0, A_PRESCALE = 10'd1, A_COMPARE = 10'd2,
                     A_COUNT = 10'd3, A_STATUS = 10'd4;

    wire       wr_en, rd_en;
    wire [9:0] addr;
    wire [3:0] be;

    ahb_lite_slave_if #(.ADDR_W(12)) u_if (
        .HCLK(HCLK), .HRESETn(HRESETn), .HSEL(HSEL), .HADDR(HADDR),
        .HTRANS(HTRANS), .HWRITE(HWRITE), .HSIZE(HSIZE), .HREADY(HREADY),
        .HREADYOUT(HREADYOUT), .HRESP(HRESP),
        .ap_read(), .wr_en(wr_en), .rd_en(rd_en), .word_addr(addr), .byte_en(be)
    );

    reg        en, periodic, irq_en, match;
    reg [15:0] prescale, psc_cnt;
    reg [31:0] compare, count;

    wire [31:0] mask = {{8{be[3]}}, {8{be[2]}}, {8{be[1]}}, {8{be[0]}}};
    wire        tick = en && (psc_cnt == prescale);
    wire        hit  = tick && (count == compare);

    always @(posedge HCLK or negedge HRESETn) begin
        if (!HRESETn) begin
            en       <= 1'b0;
            periodic <= 1'b0;
            irq_en   <= 1'b0;
            match    <= 1'b0;
            prescale <= 16'd0;
            psc_cnt  <= 16'd0;
            compare  <= 32'hFFFF_FFFF;
            count    <= 32'd0;
        end else begin
            if (!en || tick) psc_cnt <= 16'd0;
            else             psc_cnt <= psc_cnt + 16'd1;

            if (hit)       count <= 32'd0;
            else if (tick) count <= count + 32'd1;

            if (hit && !periodic) en <= 1'b0;

            // Bus writes below override the hardware updates above.
            if (wr_en) begin
                case (addr)
                    A_CTRL: if (be[0]) begin
                        en       <= HWDATA[0];
                        periodic <= HWDATA[1];
                        irq_en   <= HWDATA[2];
                    end
                    A_PRESCALE: begin
                        prescale <= (prescale & ~mask[15:0]) | (HWDATA[15:0] & mask[15:0]);
                        psc_cnt  <= 16'd0;
                    end
                    A_COMPARE: compare <= (compare & ~mask) | (HWDATA & mask);
                    A_COUNT: begin
                        count   <= (count & ~mask) | (HWDATA & mask);
                        psc_cnt <= 16'd0;
                    end
                    A_STATUS: if (be[0] && HWDATA[0]) match <= 1'b0;
                    default: ;
                endcase
            end

            // A new match is never lost to a simultaneous clear.
            if (hit) match <= 1'b1;
        end
    end

    always @* begin
        HRDATA = 32'd0;
        if (rd_en) begin
            case (addr)
                A_CTRL:     HRDATA = {29'd0, irq_en, periodic, en};
                A_PRESCALE: HRDATA = {16'd0, prescale};
                A_COMPARE:  HRDATA = compare;
                A_COUNT:    HRDATA = count;
                A_STATUS:   HRDATA = {31'd0, match};
                default: ;
            endcase
        end
    end

    assign irq = match & irq_en;
endmodule
