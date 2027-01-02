// ---------------------------------------------------------------------------
// RV32I 5-stage pipelined core (IF-ID-EX-MEM-WB), in-order, single issue.
//
//  - Harvard: separate instruction and data ports. See docs/core_interface.md.
//  - Full forwarding (EX/MEM and MEM/WB to EX, WB to ID); 1-cycle load-use stall.
//  - Predict not-taken; branches and jumps resolve in EX (2-cycle penalty).
//  - The instruction memory's output register serves as the IF/ID instruction
//    register: a fetch presented in IF returns its data in ID.
//  - Machine-mode traps (rv32i_csr): exceptions and the timer and external
//    interrupts are precise. All older instructions complete, the trapping or
//    interrupted one and everything younger has no effect, and the core jumps
//    to mtvec. Interrupts are attached to the instruction in EX.
//  - While mtvec is 0 there is no handler: a trap then stops the core, and
//    halted/trap_cause/trap_pc hold until reset.
// ---------------------------------------------------------------------------
`timescale 1ns / 1ps
`default_nettype none

module rv32i_core #(
    parameter [31:0] RESET_PC = 32'h0000_0000
) (
    input  wire        clk,
    input  wire        rst_n,        // active low; async assert, sync deassert

    // Instruction port: synchronous read, 1-cycle latency, no wait states
    output wire        imem_en,      // 0 = memory must hold imem_rdata
    output wire [31:0] imem_addr,    // byte address, word aligned
    input  wire [31:0] imem_rdata,

    // Data port: request held until the cycle in which dmem_ready = 1
    output wire        dmem_req,
    output wire        dmem_we,
    output wire [1:0]  dmem_size,    // 00 byte, 01 halfword, 10 word
    output wire [31:0] dmem_addr,    // byte address, naturally aligned
    output wire [31:0] dmem_wdata,   // replicated onto all byte lanes
    input  wire [31:0] dmem_rdata,   // full aligned word
    input  wire        dmem_ready,
    input  wire        dmem_err,     // sampled with dmem_ready

    // Interrupt requests: level, synchronous to clk, held until serviced
    input  wire        irq_timer,
    input  wire        irq_external,

    // Status
    output wire        halted,
    output wire [3:0]  trap_cause,   // mcause[3:0]
    output wire [31:0] trap_pc       // mepc
);
    localparam [3:0] CAUSE_IADDR_MISALIGNED = 4'd0,
                     CAUSE_ILLEGAL          = 4'd2,
                     CAUSE_BREAKPOINT       = 4'd3,
                     CAUSE_LOAD_MISALIGNED  = 4'd4,
                     CAUSE_LOAD_FAULT       = 4'd5,
                     CAUSE_STORE_MISALIGNED = 4'd6,
                     CAUSE_STORE_FAULT      = 4'd7,
                     CAUSE_ECALL_M          = 4'd11;

    // Pipeline control
    wire        stall_all, stall_front;
    wire        flush_if_id, flush_id_ex, flush_ex_mem;
    wire [1:0]  id_fwd_a, id_fwd_b;
    wire        ex_trap, ex_redirect;
    wire [31:2] ex_target;
    wire        mem_wait, mem_fault;
    wire        irq_pending;
    wire        sys_redirect;       // cycle after a trap or MRET left EX; EX is empty
    wire [31:0] sys_target;

    // ---------------------------------------------------------------- IF ---
    reg [31:0] pc;
    reg        fetch_on;    // low during reset so that no fetch is lost

    assign imem_addr = pc;
    assign imem_en   = fetch_on && !stall_front && !halted;

    always @(posedge clk or negedge rst_n)
        if (!rst_n) fetch_on <= 1'b0;
        else        fetch_on <= 1'b1;

    always @(posedge clk or negedge rst_n)
        if (!rst_n)                          pc <= {RESET_PC[31:2], 2'b00};
        else if (sys_redirect)               pc <= sys_target;
        else if (!stall_all && ex_redirect)  pc <= {ex_target, 2'b00};
        else if (imem_en)                    pc <= pc + 32'd4;

    // IF/ID (the instruction itself is held by the instruction memory)
    reg        id_valid;
    reg [31:0] id_pc;

    always @(posedge clk or negedge rst_n)
        if (!rst_n) begin
            id_valid <= 1'b0;
            id_pc    <= 32'b0;
        end else if (!stall_all) begin
            if (flush_if_id)       id_valid <= 1'b0;
            else if (!stall_front) begin
                id_valid <= imem_en;
                id_pc    <= pc;
            end
        end

    // ---------------------------------------------------------------- ID ---
    wire [31:0] id_instr = imem_rdata;
    wire [4:0]  id_rs1   = id_instr[19:15];
    wire [4:0]  id_rs2   = id_instr[24:20];
    wire [31:0] id_imm, id_rs1_data, id_rs2_data;
    wire [3:0]  id_alu_op;
    wire        id_alu_a_pc, id_alu_b_imm, id_use_rs1, id_use_rs2, id_rd_we;
    wire        id_is_load, id_is_store, id_is_branch, id_is_jal, id_is_jalr;
    wire        id_is_lui, id_is_ecall, id_is_ebreak, id_illegal;
    wire        id_is_csr, id_csr_we, id_is_mret;

    rv32i_decoder u_decoder (
        .instr(id_instr), .imm(id_imm), .alu_op(id_alu_op),
        .alu_a_pc(id_alu_a_pc), .alu_b_imm(id_alu_b_imm),
        .use_rs1(id_use_rs1), .use_rs2(id_use_rs2), .rd_we(id_rd_we),
        .is_load(id_is_load), .is_store(id_is_store), .is_branch(id_is_branch),
        .is_jal(id_is_jal), .is_jalr(id_is_jalr), .is_lui(id_is_lui),
        .is_ecall(id_is_ecall), .is_ebreak(id_is_ebreak),
        .is_csr(id_is_csr), .csr_we(id_csr_we), .is_mret(id_is_mret),
        .illegal(id_illegal)
    );

    reg         wb_valid, wb_rd_we;
    reg  [4:0]  wb_rd;
    reg  [31:0] wb_data;

    rv32i_regfile u_regfile (
        .clk(clk), .we(wb_valid && wb_rd_we), .waddr(wb_rd), .wdata(wb_data),
        .raddr1(id_rs1), .rdata1(id_rs1_data),
        .raddr2(id_rs2), .rdata2(id_rs2_data)
    );

    // ID/EX
    reg         ex_valid;
    reg  [31:0] ex_pc, ex_rs1_data, ex_rs2_data, ex_imm;
    reg  [4:0]  ex_rd;
    reg  [1:0]  fwd_a, fwd_b;    // operand sources, chosen in ID
    reg  [2:0]  ex_funct3;
    reg  [3:0]  ex_alu_op;
    reg         ex_alu_a_pc, ex_alu_b_imm, ex_rd_we;
    reg         ex_is_load, ex_is_store, ex_is_branch, ex_is_jal, ex_is_jalr;
    reg         ex_is_lui, ex_is_ecall, ex_is_ebreak, ex_illegal;
    reg         ex_is_csr, ex_csr_we, ex_is_mret;
    reg  [4:0]  ex_zimm;         // rs1 field: immediate of CSRRWI/SI/CI

    always @(posedge clk or negedge rst_n)
        if (!rst_n)          ex_valid <= 1'b0;
        else if (!stall_all) ex_valid <= id_valid && !flush_id_ex;

    always @(posedge clk)       // payload needs no reset: qualified by ex_valid
        if (!stall_all) begin
            ex_pc        <= id_pc;
            ex_rs1_data  <= id_rs1_data;
            ex_rs2_data  <= id_rs2_data;
            ex_imm       <= id_imm;
            fwd_a        <= id_fwd_a;
            fwd_b        <= id_fwd_b;
            ex_rd        <= id_instr[11:7];
            ex_funct3    <= id_instr[14:12];
            ex_alu_op    <= id_alu_op;
            ex_alu_a_pc  <= id_alu_a_pc;
            ex_alu_b_imm <= id_alu_b_imm;
            ex_rd_we     <= id_rd_we;
            ex_is_load   <= id_is_load;
            ex_is_store  <= id_is_store;
            ex_is_branch <= id_is_branch;
            ex_is_jal    <= id_is_jal;
            ex_is_jalr   <= id_is_jalr;
            ex_is_lui    <= id_is_lui;
            ex_is_ecall  <= id_is_ecall;
            ex_is_ebreak <= id_is_ebreak;
            ex_illegal   <= id_illegal;
            ex_is_csr    <= id_is_csr;
            ex_csr_we    <= id_csr_we;
            ex_is_mret   <= id_is_mret;
            ex_zimm      <= id_rs1;
        end

    // ---------------------------------------------------------------- EX ---
    reg         mem_valid, mem_rd_we, mem_is_load, mem_is_store;
    reg  [31:0] mem_pc, mem_result, mem_store_data;
    reg  [4:0]  mem_rd;
    reg  [2:0]  mem_funct3;

    wire [31:0] ex_a = fwd_a[1] ? mem_result : fwd_a[0] ? wb_data : ex_rs1_data;
    wire [31:0] ex_b = fwd_b[1] ? mem_result : fwd_b[0] ? wb_data : ex_rs2_data;
    wire [31:0] ex_alu_y;

    rv32i_alu u_alu (
        .a(ex_alu_a_pc ? ex_pc : ex_a), .b(ex_alu_b_imm ? ex_imm : ex_b),
        .op(ex_alu_op), .y(ex_alu_y)
    );

    // Branch / jump
    wire ex_eq  = (ex_a == ex_b);
    wire ex_lt  = ($signed(ex_a) < $signed(ex_b));
    wire ex_ltu = (ex_a < ex_b);
    wire ex_cmp = ex_funct3[2] ? (ex_funct3[1] ? ex_ltu : ex_lt) : ex_eq;
    wire ex_taken = ex_is_jal || ex_is_jalr || (ex_is_branch && (ex_cmp ^ ex_funct3[0]));

    /* verilator lint_off UNUSEDSIGNAL */   // bit 0 is dropped (JALR rule)
    wire [31:0] ex_target_sum = (ex_is_jalr ? ex_a : ex_pc) + ex_imm;
    /* verilator lint_on UNUSEDSIGNAL */
    assign ex_target = ex_target_sum[31:2];       // bit 1 set: ex_target_mis

    // Traps detected in EX (mutually exclusive by instruction type)
    wire [1:0] ex_maddr = ex_a[1:0] + ex_imm[1:0];
    wire ex_misaligned = ((ex_funct3[1:0] == 2'b01) && ex_maddr[0]) ||
                         ((ex_funct3[1:0] == 2'b10) && (ex_maddr != 2'b00));
    wire ex_target_mis = ex_taken && ex_target_sum[1];
    wire ex_exc_op = ex_illegal || ex_is_ecall || ex_is_ebreak ||
                     ((ex_is_load || ex_is_store) && ex_misaligned);
    wire ex_exc    = ex_exc_op || ex_target_mis;

    // An interrupt takes the place of the instruction in EX, which has had no
    // effect yet: mepc points to it and it runs after MRET. It wins over an
    // exception of that instruction.
    wire ex_irq    = ex_valid && irq_pending;

    // A misaligned target or an interrupted jump also redirects, which is
    // harmless: sys_redirect overrides the PC in the next cycle. This keeps the
    // target adder out of the redirect and flush paths.
    assign ex_trap     = ex_valid && (ex_exc || irq_pending);
    assign ex_redirect = ex_valid && ex_taken;

    wire [3:0] ex_cause = ex_illegal   ? CAUSE_ILLEGAL :
                          ex_is_ecall  ? CAUSE_ECALL_M :
                          ex_is_ebreak ? CAUSE_BREAKPOINT :
                          ex_is_load   ? CAUSE_LOAD_MISALIGNED :
                          ex_is_store  ? CAUSE_STORE_MISALIGNED : CAUSE_IADDR_MISALIGNED;

    wire [31:0] csr_rdata;
    wire [31:0] ex_result = (ex_is_jal || ex_is_jalr) ? ex_pc + 32'd4 :
                            ex_is_lui                 ? ex_imm :
                            ex_is_csr                 ? csr_rdata : ex_alu_y;

    // CSRs. mem_fault is a trap of the older instruction in MEM. When any trap
    // occurs, rv32i_csr ignores the CSR write or MRET in EX in the same cycle.
    wire        ex_done   = ex_valid && !stall_all;
    wire [3:0]  mem_cause = mem_is_store ? CAUSE_STORE_FAULT : CAUSE_LOAD_FAULT;

    rv32i_csr u_csr (
        .clk(clk), .rst_n(rst_n),
        .irq_timer(irq_timer), .irq_external(irq_external), .irq_pending(irq_pending),
        .addr(ex_imm[11:0]), .rdata(csr_rdata), .we(ex_done && ex_csr_we),
        .op(ex_funct3[1:0]), .operand(ex_funct3[2] ? {27'b0, ex_zimm} : ex_a),
        .trap_valid(!stall_all && (mem_fault || ex_trap)),
        .trap_is_irq(!mem_fault && ex_irq),
        .trap_exc_cause(mem_fault ? mem_cause : ex_cause),
        .trap_epc(mem_fault ? mem_pc : ex_pc),
        .mret_valid(ex_done && ex_is_mret),
        .redirect(sys_redirect), .redirect_pc(sys_target),
        .halted(halted), .cause_code(trap_cause), .epc(trap_pc)
    );

    // EX/MEM
    always @(posedge clk or negedge rst_n)
        if (!rst_n)          mem_valid <= 1'b0;
        else if (!stall_all) mem_valid <= ex_valid && !ex_exc && !irq_pending && !flush_ex_mem;

    always @(posedge clk)
        if (!stall_all) begin
            mem_pc         <= ex_pc;
            mem_result     <= ex_result;
            mem_store_data <= ex_b;
            mem_rd         <= ex_rd;
            mem_rd_we      <= ex_rd_we;
            mem_funct3     <= ex_funct3;
            mem_is_load    <= ex_is_load;
            mem_is_store   <= ex_is_store;
        end

    // --------------------------------------------------------------- MEM ---
    assign dmem_req   = mem_valid && (mem_is_load || mem_is_store);
    assign dmem_we    = mem_is_store;
    assign dmem_size  = mem_funct3[1:0];
    assign dmem_addr  = mem_result;
    assign dmem_wdata = (mem_funct3[1:0] == 2'b00) ? {4{mem_store_data[7:0]}}  :
                        (mem_funct3[1:0] == 2'b01) ? {2{mem_store_data[15:0]}} :
                                                     mem_store_data;
    assign mem_wait   = dmem_req && !dmem_ready;
    assign mem_fault  = dmem_req && dmem_ready && dmem_err;

    wire [15:0] load_half = mem_result[1] ? dmem_rdata[31:16] : dmem_rdata[15:0];
    wire [7:0]  load_byte = mem_result[0] ? load_half[15:8]   : load_half[7:0];
    reg  [31:0] load_data;
    always @(*)
        case (mem_funct3)
            3'b000:  load_data = {{24{load_byte[7]}},  load_byte};   // LB
            3'b001:  load_data = {{16{load_half[15]}}, load_half};   // LH
            3'b100:  load_data = {24'b0, load_byte};                 // LBU
            3'b101:  load_data = {16'b0, load_half};                 // LHU
            default: load_data = dmem_rdata;                         // LW
        endcase

    // MEM/WB. Frozen together with the other stages during a data-port wait so
    // that an instruction held in EX keeps its MEM/WB forwarding source.
    always @(posedge clk or negedge rst_n)
        if (!rst_n)          wb_valid <= 1'b0;
        else if (!stall_all) wb_valid <= mem_valid && !mem_fault;

    always @(posedge clk)
        if (!stall_all) begin
            wb_rd    <= mem_rd;
            wb_rd_we <= mem_rd_we;
            wb_data  <= mem_is_load ? load_data : mem_result;
        end

    // ------------------------------------------------------ hazard logic ---
    rv32i_hazard u_hazard (
        .id_valid(id_valid), .id_use_rs1(id_use_rs1), .id_use_rs2(id_use_rs2),
        .id_rs1(id_rs1), .id_rs2(id_rs2),
        .ex_valid(ex_valid), .ex_is_load(ex_is_load),
        .ex_rd_we(ex_valid && ex_rd_we), .ex_rd(ex_rd),
        .ex_kill_younger(ex_redirect || ex_irq || (ex_valid && (ex_exc_op || ex_is_mret))),
        .sys_redirect(sys_redirect),
        .mem_rd_we(mem_valid && mem_rd_we), .mem_rd(mem_rd),
        .mem_wait(mem_wait), .mem_fault(mem_fault),
        .id_fwd_a(id_fwd_a), .id_fwd_b(id_fwd_b),
        .stall_all(stall_all), .stall_front(stall_front),
        .flush_if_id(flush_if_id), .flush_id_ex(flush_id_ex),
        .flush_ex_mem(flush_ex_mem)
    );
endmodule

`default_nettype wire
