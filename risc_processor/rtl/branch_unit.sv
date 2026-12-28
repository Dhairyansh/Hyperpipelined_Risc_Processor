`timescale 1ns/1ps

// ============================================================================
// branch_unit: is this branch taken? (combinational)
// ============================================================================
module branch_unit
    import cpu_pkg::*;
(
    input  logic [3:0]  op,
    input  logic [15:0] d,              // value of rd
    input  logic [15:0] a,              // value of rs1
    output logic        is_branch,      // any branch or jump
    output logic        taken
);
    assign is_branch = (op == BEQ) || (op == BNE) || (op == BLT) || (op == JMP);

    always_comb begin
        case (op)
            BEQ:     taken = (d == a);
            BNE:     taken = (d != a);
            BLT:     taken = ($signed(d) < $signed(a));
            JMP:     taken = 1'b1;
            default: taken = 1'b0;
        endcase
    end
endmodule
