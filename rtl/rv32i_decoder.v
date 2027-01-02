// RV32I instruction decoder and immediate generator (combinational)
`timescale 1ns / 1ps
`default_nettype none

module rv32i_decoder (
    input  wire [31:0] instr,
    output reg  [31:0] imm,
    output reg  [3:0]  alu_op,
    output reg         alu_a_pc,    // ALU operand A: 1 = PC, 0 = rs1
    output reg         alu_b_imm,   // ALU operand B: 1 = imm, 0 = rs2
    output reg         use_rs1,
    output reg         use_rs2,
    output reg         rd_we,
    output reg         is_load,
    output reg         is_store,
    output reg         is_branch,
    output reg         is_jal,
    output reg         is_jalr,
    output reg         is_lui,
    output reg         is_ecall,
    output reg         is_ebreak,
    output reg         is_csr,      // CSRRW/S/C and the immediate forms
    output reg         csr_we,      // CSRRS/C with a zero operand only read
    output reg         is_mret,
    output reg         illegal
);
    localparam OP_LUI    = 7'b0110111, OP_AUIPC = 7'b0010111, OP_JAL   = 7'b1101111,
               OP_JALR   = 7'b1100111, OP_BR    = 7'b1100011, OP_LOAD  = 7'b0000011,
               OP_STORE  = 7'b0100011, OP_IMM   = 7'b0010011, OP_REG   = 7'b0110011,
               OP_FENCE  = 7'b0001111, OP_SYS   = 7'b1110011;

    wire [6:0] opcode = instr[6:0];
    wire [2:0] funct3 = instr[14:12];
    wire [6:0] funct7 = instr[31:25];

    wire [31:0] imm_i = {{20{instr[31]}}, instr[31:20]};
    wire [31:0] imm_s = {{20{instr[31]}}, instr[31:25], instr[11:7]};
    wire [31:0] imm_b = {{19{instr[31]}}, instr[31], instr[7], instr[30:25], instr[11:8], 1'b0};
    wire [31:0] imm_u = {instr[31:12], 12'b0};
    wire [31:0] imm_j = {{11{instr[31]}}, instr[31], instr[19:12], instr[20], instr[30:21], 1'b0};

    // CSRs that exist. Top address bits 11 mean read-only.
    wire [11:0] csr_addr = instr[31:20];
    reg         csr_exists;
    always @(*)
        case (csr_addr)
            12'h300, 12'h301, 12'h304, 12'h305, 12'h310,    // mstatus misa mie mtvec mstatush
            12'h340, 12'h341, 12'h342, 12'h343, 12'h344,    // mscratch mepc mcause mtval mip
            12'hF11, 12'hF12, 12'hF13, 12'hF14, 12'hF15:    // IDs, mconfigptr
                     csr_exists = 1'b1;
            default: csr_exists = 1'b0;
        endcase

    always @(*) begin
        imm       = imm_i;
        alu_op    = 4'b0000;        // ADD
        alu_a_pc  = 1'b0;
        alu_b_imm = 1'b1;
        use_rs1   = 1'b0;
        use_rs2   = 1'b0;
        rd_we     = 1'b0;
        is_load   = 1'b0;
        is_store  = 1'b0;
        is_branch = 1'b0;
        is_jal    = 1'b0;
        is_jalr   = 1'b0;
        is_lui    = 1'b0;
        is_ecall  = 1'b0;
        is_ebreak = 1'b0;
        is_csr    = 1'b0;
        csr_we    = 1'b0;
        is_mret   = 1'b0;
        illegal   = 1'b0;

        case (opcode)
            OP_LUI: begin
                imm = imm_u; is_lui = 1'b1; rd_we = 1'b1;
            end
            OP_AUIPC: begin
                imm = imm_u; alu_a_pc = 1'b1; rd_we = 1'b1;
            end
            OP_JAL: begin
                imm = imm_j; is_jal = 1'b1; rd_we = 1'b1;
            end
            OP_JALR: begin
                is_jalr = 1'b1; use_rs1 = 1'b1; rd_we = 1'b1;
                illegal = (funct3 != 3'b000);
            end
            OP_BR: begin
                imm = imm_b; is_branch = 1'b1; use_rs1 = 1'b1; use_rs2 = 1'b1;
                illegal = (funct3[2:1] == 2'b01);
            end
            OP_LOAD: begin
                is_load = 1'b1; use_rs1 = 1'b1; rd_we = 1'b1;
                illegal = (funct3 == 3'b011) || (funct3[2:1] == 2'b11);
            end
            OP_STORE: begin
                imm = imm_s; is_store = 1'b1; use_rs1 = 1'b1; use_rs2 = 1'b1;
                illegal = funct3[2] || (funct3 == 3'b011);
            end
            OP_IMM: begin
                use_rs1 = 1'b1; rd_we = 1'b1;
                alu_op  = {(funct3 == 3'b101) & instr[30], funct3};
                illegal = ((funct3 == 3'b001) && (funct7 != 7'b0000000)) ||
                          ((funct3 == 3'b101) && (funct7 != 7'b0000000)
                                              && (funct7 != 7'b0100000));
            end
            OP_REG: begin
                use_rs1 = 1'b1; use_rs2 = 1'b1; rd_we = 1'b1;
                alu_b_imm = 1'b0;
                alu_op  = {instr[30], funct3};
                illegal = !((funct7 == 7'b0000000) ||
                            ((funct7 == 7'b0100000) &&
                             ((funct3 == 3'b000) || (funct3 == 3'b101))));
            end
            OP_FENCE:                   // FENCE is a NOP; FENCE.I is not RV32I
                illegal = (funct3 != 3'b000);
            OP_SYS:
                if (funct3 == 3'b000) begin
                    is_ecall  = (instr == 32'h0000_0073);
                    is_ebreak = (instr == 32'h0010_0073);
                    is_mret   = (instr == 32'h3020_0073);
                    illegal   = !(is_ecall || is_ebreak || is_mret ||
                                  (instr == 32'h1050_0073));    // WFI is a NOP
                end else begin
                    is_csr    = 1'b1;
                    use_rs1   = !funct3[2];
                    rd_we     = 1'b1;
                    csr_we    = (funct3[1:0] == 2'b01) || (instr[19:15] != 5'd0);
                    illegal   = (funct3 == 3'b100) || !csr_exists ||
                                (csr_we && (csr_addr[11:10] == 2'b11));
                end
            default: illegal = 1'b1;
        endcase

        // The other outputs are not masked when illegal = 1: the core discards
        // the instruction in EX, and masking here would lengthen the ID path.
    end
endmodule

`default_nettype wire
