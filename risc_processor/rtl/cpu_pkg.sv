`timescale 1ns/1ps

// ============================================================================
// cpu_pkg: opcodes, the decoded-instruction type, and shared helper functions
// This file must be compiled before the others.
// ============================================================================
package cpu_pkg;

    // ---------------- Opcodes ----------------
    localparam logic [3:0] ADD  = 4'h0;
    localparam logic [3:0] SUB  = 4'h1;
    localparam logic [3:0] AND  = 4'h2;
    localparam logic [3:0] OR   = 4'h3;
    localparam logic [3:0] XOR  = 4'h4;
    localparam logic [3:0] ADDI = 4'h5;
    localparam logic [3:0] BEQ  = 4'h6;
    localparam logic [3:0] BNE  = 4'h7;
    localparam logic [3:0] BLT  = 4'h8;     // signed compare
    localparam logic [3:0] JMP  = 4'h9;
    localparam logic [3:0] HALT = 4'hA;
    localparam logic [3:0] LD   = 4'hD;
    localparam logic [3:0] ST   = 4'hE;
    localparam logic [3:0] NOP  = 4'hF;

    localparam logic [15:0] NOP_INST = 16'hF000;

    // ---------------- One decoded instruction ----------------
    typedef struct packed {
        logic        valid;
        logic [15:0] inst;          // original instruction word
        logic [3:0]  op;
        logic [2:0]  rd;
        logic [2:0]  rs1;
        logic [2:0]  rs2;
        logic [15:0] imm;
        logic        uses_a;        // reads rs1
        logic        uses_b;        // reads rs2
        logic        reads_rd;      // reads rd: store data, or a branch operand
        logic        writes_rd;
        logic        is_load;
        logic        is_store;
    } instr_t;

    localparam instr_t EMPTY = {1'b0, NOP_INST, NOP, 9'b0, 16'b0, 6'b0};

    // ---------------- Two lanes: [0] is the older, [1] the younger ----------
    typedef instr_t      [1:0] packet_t;
    typedef logic [1:0][15:0]  data_t;      // one 16-bit value per lane

    // ---------------- Helper functions ----------------

    // Unused opcodes and uninitialised (X) memory count as NOP
    function automatic logic is_real_inst(input logic [15:0] x);
        case (x[15:12])
            ADD, SUB, AND, OR, XOR, ADDI, LD, ST,
            BEQ, BNE, BLT, JMP, HALT: is_real_inst = 1'b1;
            default:                  is_real_inst = 1'b0;
        endcase
    endfunction

    // Does the younger instruction need a register that the older one writes?
    function automatic logic depends_on(input instr_t younger, input instr_t older);
        depends_on = older.valid && younger.valid &&
                     older.writes_rd && (older.rd != 3'd0) &&
                     ((younger.uses_a   && (older.rd == younger.rs1)) ||
                      (younger.uses_b   && (older.rd == younger.rs2)) ||
                      (younger.reads_rd && (older.rd == younger.rd)));
    endfunction

    // Value of a register, taking results that are being written back right now.
    // Lane 1 is younger, so it wins. r0 is always zero.
    function automatic logic [15:0] wb_bypass(
        input logic [2:0]  addr,
        input logic [15:0] fallback,
        input packet_t     wb,
        input data_t       wb_result
    );
        if (addr == 3'd0)
            wb_bypass = 16'b0;
        else if (wb[1].valid && wb[1].writes_rd && (wb[1].rd == addr))
            wb_bypass = wb_result[1];
        else if (wb[0].valid && wb[0].writes_rd && (wb[0].rd == addr))
            wb_bypass = wb_result[0];
        else
            wb_bypass = fallback;
    endfunction

endpackage
