// Forwarding, stall and flush control (combinational)
//
// Priority: memory wait (freezes everything) > MEM fault > EX redirect/trap
//           > load-use stall.
`timescale 1ns / 1ps
`default_nettype none

module rv32i_hazard (
    // ID
    input  wire       id_valid,
    input  wire       id_use_rs1,
    input  wire       id_use_rs2,
    input  wire [4:0] id_rs1,
    input  wire [4:0] id_rs2,
    // EX
    input  wire       ex_valid,
    input  wire       ex_is_load,
    input  wire [4:0] ex_rs1,
    input  wire [4:0] ex_rs2,
    input  wire [4:0] ex_rd,
    input  wire       ex_kill_younger,  // taken branch, jump or trap in EX
    // MEM
    input  wire       mem_rd_we,        // valid, writes rd
    input  wire [4:0] mem_rd,
    input  wire       mem_wait,         // data port waiting for ready
    input  wire       mem_fault,        // data port completed with error
    // WB
    input  wire       wb_rd_we,         // valid, writes rd
    input  wire [4:0] wb_rd,
    // Operand forwarding: 00 = ID/EX, 01 = MEM/WB, 10 = EX/MEM
    output wire [1:0] fwd_a,
    output wire [1:0] fwd_b,
    // Pipeline control
    output wire       stall_all,        // freeze every stage, WB included
    output wire       stall_front,      // hold PC, fetch and IF/ID
    output wire       flush_if_id,
    output wire       flush_id_ex,
    output wire       flush_ex_mem
);
    // The younger producer (EX/MEM) wins over the older one (MEM/WB).
    assign fwd_a = (mem_rd_we && (mem_rd != 5'd0) && (mem_rd == ex_rs1)) ? 2'b10 :
                   (wb_rd_we  && (wb_rd  != 5'd0) && (wb_rd  == ex_rs1)) ? 2'b01 : 2'b00;
    assign fwd_b = (mem_rd_we && (mem_rd != 5'd0) && (mem_rd == ex_rs2)) ? 2'b10 :
                   (wb_rd_we  && (wb_rd  != 5'd0) && (wb_rd  == ex_rs2)) ? 2'b01 : 2'b00;

    wire load_use = id_valid && ex_valid && ex_is_load && (ex_rd != 5'd0) &&
                    ((id_use_rs1 && (id_rs1 == ex_rd)) ||
                     (id_use_rs2 && (id_rs2 == ex_rd)));

    assign stall_all    = mem_wait;
    assign flush_ex_mem = mem_fault;
    assign flush_if_id  = mem_fault || ex_kill_younger;
    assign flush_id_ex  = mem_fault || ex_kill_younger || load_use;
    assign stall_front  = mem_wait || (load_use && !flush_if_id);
endmodule

`default_nettype wire
