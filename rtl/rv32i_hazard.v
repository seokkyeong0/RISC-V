// Forwarding, stall and flush control (combinational)
//
// Priority: memory wait (freezes everything) > MEM fault > EX redirect/trap
//           > load-use stall.
`timescale 1ns / 1ps
`default_nettype none

module rv32i_hazard (
    // ID (the instruction that enters EX next)
    input  wire       id_valid,
    input  wire       id_use_rs1,
    input  wire       id_use_rs2,
    input  wire [4:0] id_rs1,
    input  wire [4:0] id_rs2,
    // EX
    input  wire       ex_valid,
    input  wire       ex_is_load,
    input  wire       ex_rd_we,         // valid, writes rd
    input  wire [4:0] ex_rd,
    input  wire       ex_kill_younger,  // taken branch, jump, trap or MRET in EX
    input  wire       sys_redirect,     // PC is being set to a trap handler or mepc
    // MEM
    input  wire       mem_rd_we,        // valid, writes rd
    input  wire [4:0] mem_rd,
    input  wire       mem_wait,         // data port waiting for ready
    input  wire       mem_fault,        // data port completed with error
    // Operand forwarding, to be registered in ID/EX so that EX starts with the
    // select already known: 00 = ID/EX, 01 = MEM/WB, 10 = EX/MEM
    output wire [1:0] id_fwd_a,
    output wire [1:0] id_fwd_b,
    // Pipeline control
    output wire       stall_all,        // freeze every stage, WB included
    output wire       stall_front,      // hold PC, fetch and IF/ID
    output wire       flush_if_id,
    output wire       flush_id_ex,
    output wire       flush_ex_mem
);
    // The younger producer (EX/MEM) wins over the older one (MEM/WB).
    // Evaluated one stage early: the producers now in EX and MEM will be in
    // EX/MEM and MEM/WB when the ID instruction is in EX. If either of them faults, the ID
    // instruction is flushed and the select does not matter.
    assign id_fwd_a = (ex_rd_we  && (ex_rd  != 5'd0) && (ex_rd  == id_rs1)) ? 2'b10 :
                      (mem_rd_we && (mem_rd != 5'd0) && (mem_rd == id_rs1)) ? 2'b01 : 2'b00;
    assign id_fwd_b = (ex_rd_we  && (ex_rd  != 5'd0) && (ex_rd  == id_rs2)) ? 2'b10 :
                      (mem_rd_we && (mem_rd != 5'd0) && (mem_rd == id_rs2)) ? 2'b01 : 2'b00;

    wire load_use = id_valid && ex_valid && ex_is_load && (ex_rd != 5'd0) &&
                    ((id_use_rs1 && (id_rs1 == ex_rd)) ||
                     (id_use_rs2 && (id_rs2 == ex_rd)));

    assign stall_all    = mem_wait;
    assign flush_ex_mem = mem_fault;
    assign flush_if_id  = mem_fault || ex_kill_younger || sys_redirect;
    assign flush_id_ex  = mem_fault || ex_kill_younger || load_use;
    // Not gated with flush_if_id, to keep the branch compare out of the fetch
    // enable. Both can only be true when a load in EX traps, is interrupted, or
    // MEM faults; then the held fetch is never used, because the next cycle has
    // no load in EX and sets the PC (or the core has halted).
    assign stall_front  = mem_wait || load_use;
endmodule

`default_nettype wire
