// ---------------------------------------------------------------------------
// Machine-mode CSRs, trap entry/return and interrupt selection
//
//  - Everything here happens in the EX stage: a CSR instruction reads and
//    writes its CSR in the same cycle, so the next instruction always sees the
//    new value and CSRs need no forwarding.
//  - trap_valid (exception or interrupt) and mret_valid are one-cycle events.
//    The jump they cause is registered: in the next cycle `redirect` is 1 and
//    `redirect_pc` goes to the PC. This keeps the CSRs out of the EX critical
//    path and costs one cycle more than a taken branch.
//  - If a trap occurs while mtvec is 0 (its reset value), there is no handler
//    to jump to, and the core halts instead.
// ---------------------------------------------------------------------------
`timescale 1ns / 1ps
`default_nettype none

module rv32i_csr (
    input  wire        clk,
    input  wire        rst_n,

    // Interrupt requests, level, synchronous to clk
    input  wire        irq_timer,
    input  wire        irq_external,
    output wire        irq_pending,     // enabled, and mstatus.MIE = 1

    // CSR instruction in EX
    input  wire [11:0] addr,
    output reg  [31:0] rdata,
    input  wire        we,              // CSR write in EX, ignored on a trap
    input  wire [1:0]  op,              // funct3[1:0]: 01 write, 10 set, 11 clear
    input  wire [31:0] operand,         // rs1 or zero-extended immediate

    // Trap entry and return
    input  wire        trap_valid,
    input  wire        trap_is_irq,
    input  wire [3:0]  trap_exc_cause,  // used when trap_is_irq = 0
    /* verilator lint_off UNUSEDSIGNAL */   // instructions are word aligned
    input  wire [31:0] trap_epc,
    /* verilator lint_on UNUSEDSIGNAL */
    input  wire        mret_valid,

    output reg         redirect,
    output reg  [31:0] redirect_pc,
    output reg         halted,
    output wire [3:0]  cause_code,      // mcause[3:0]
    output wire [31:0] epc              // mepc
);
    localparam [11:0] A_MSTATUS  = 12'h300, A_MISA   = 12'h301, A_MIE  = 12'h304,
                      A_MTVEC    = 12'h305, A_MSCRATCH = 12'h340, A_MEPC = 12'h341,
                      A_MCAUSE   = 12'h342, A_MIP    = 12'h344;
    localparam [3:0]  IRQ_TIMER  = 4'd7, IRQ_EXTERNAL = 4'd11;

    reg        mst_mie, mst_mpie;       // mstatus.MIE, mstatus.MPIE
    reg        mie_mtie, mie_meie;      // mie
    reg        mip_mtip, mip_meip;      // mip: registered copies of the irq lines
    reg [31:2] mtvec, mepc;
    reg        mcause_irq;
    reg [3:0]  mcause_code;
    reg [31:0] mscratch;

    // ------------------------------------------------------- interrupts ---
    wire   take_external = mip_meip && mie_meie;        // wins over the timer
    wire   take_timer    = mip_mtip && mie_mtie;
    assign irq_pending   = mst_mie && (take_external || take_timer);

    // ------------------------------------------------------------- read ---
    // CSRs that exist but are not listed (mtval, mhartid, ...) read as zero.
    // Addresses that do not exist are illegal instructions (rv32i_decoder).
    always @(*)
        case (addr)
            A_MSTATUS:  rdata = {19'b0, 2'b11, 3'b0, mst_mpie, 3'b0, mst_mie, 3'b0};
            A_MISA:     rdata = 32'h4000_0100;          // RV32, I
            A_MIE:      rdata = {20'b0, mie_meie, 3'b0, mie_mtie, 7'b0};
            A_MTVEC:    rdata = {mtvec, 2'b00};         // direct mode only
            A_MSCRATCH: rdata = mscratch;
            A_MEPC:     rdata = {mepc, 2'b00};
            A_MCAUSE:   rdata = {mcause_irq, 27'b0, mcause_code};
            A_MIP:      rdata = {20'b0, mip_meip, 3'b0, mip_mtip, 7'b0};
            default:    rdata = 32'b0;
        endcase

    wire [31:0] wdata = (op == 2'b10) ? (rdata |  operand) :
                        (op == 2'b11) ? (rdata & ~operand) : operand;

    // ------------------------------------------------------------ state ---
    // A trap wins over the MRET or CSR write in EX: that instruction did not run.
    always @(posedge clk or negedge rst_n)
        if (!rst_n) begin
            mst_mie     <= 1'b0;        // interrupts are off after reset
            mst_mpie    <= 1'b0;
            mie_mtie    <= 1'b0;
            mie_meie    <= 1'b0;
            mip_mtip    <= 1'b0;
            mip_meip    <= 1'b0;
            mtvec       <= 30'b0;
            mepc        <= 30'b0;
            mcause_irq  <= 1'b0;
            mcause_code <= 4'd0;
            mscratch    <= 32'b0;
        end else begin
            mip_mtip <= irq_timer;
            mip_meip <= irq_external;

            if (trap_valid) begin
                mepc        <= trap_epc[31:2];
                mcause_irq  <= trap_is_irq;
                mcause_code <= !trap_is_irq  ? trap_exc_cause :
                               take_external ? IRQ_EXTERNAL : IRQ_TIMER;
                mst_mpie    <= mst_mie;
                mst_mie     <= 1'b0;
            end else if (mret_valid) begin
                mst_mie     <= mst_mpie;
                mst_mpie    <= 1'b1;
            end else if (we)
                case (addr)
                    A_MSTATUS:  {mst_mpie, mst_mie}       <= {wdata[7], wdata[3]};
                    A_MIE:      {mie_meie, mie_mtie}      <= {wdata[11], wdata[7]};
                    A_MTVEC:    mtvec                     <= wdata[31:2];
                    A_MSCRATCH: mscratch                  <= wdata;
                    A_MEPC:     mepc                      <= wdata[31:2];
                    A_MCAUSE:   {mcause_irq, mcause_code} <= {wdata[31], wdata[3:0]};
                    default: ;                      // mip, misa, mtval: no effect
                endcase
        end

    // ---------------------------------------------- jump to/from handler ---
    wire no_handler = (mtvec == 30'b0);

    always @(posedge clk or negedge rst_n)
        if (!rst_n) begin
            redirect <= 1'b0;
            halted   <= 1'b0;
        end else begin
            redirect <= trap_valid ? !no_handler : mret_valid;
            if (trap_valid && no_handler) halted <= 1'b1;
        end

    always @(posedge clk)
        redirect_pc <= trap_valid ? {mtvec, 2'b00} : {mepc, 2'b00};

    assign cause_code = mcause_code;
    assign epc        = {mepc, 2'b00};
endmodule

`default_nettype wire
