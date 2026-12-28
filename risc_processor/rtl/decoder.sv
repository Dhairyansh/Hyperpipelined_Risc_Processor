`timescale 1ns/1ps

// ============================================================================
// decoder: turns one instruction word into control signals (combinational)
// ============================================================================
module decoder
    import cpu_pkg::*;
(
    input  logic        valid,
    input  logic [15:0] inst,
    output instr_t      d
);
    logic [3:0] op;
    logic       alu_reg, branch;

    assign op      = valid ? inst[15:12] : NOP;     // NOP sets none of the flags
    assign alu_reg = (op == ADD) || (op == SUB) || (op == AND) || (op == OR) || (op == XOR);
    assign branch  = (op == BEQ) || (op == BNE) || (op == BLT);

    // Fields
    assign d.valid     = valid;
    assign d.inst      = inst;
    assign d.op        = op;
    assign d.rd        = inst[11:9];
    assign d.rs1       = inst[8:6];
    assign d.rs2       = inst[5:3];
    assign d.imm       = {{10{inst[5]}}, inst[5:0]};    // sign-extended

    // Control signals
    assign d.uses_a    = alu_reg || branch || (op == ADDI) || (op == LD) || (op == ST);
    assign d.uses_b    = alu_reg;
    assign d.reads_rd  = branch || (op == ST);
    assign d.writes_rd = alu_reg || (op == ADDI) || (op == LD);
    assign d.is_load   = (op == LD);
    assign d.is_store  = (op == ST);
endmodule
