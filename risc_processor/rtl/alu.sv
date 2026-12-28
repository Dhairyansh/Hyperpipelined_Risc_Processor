`timescale 1ns/1ps

// ============================================================================
// alu: 16-bit arithmetic and logic (combinational)
// Also adds the offset for load and store addresses.
// ============================================================================
module alu
    import cpu_pkg::*;
(
    input  logic [3:0]  op,
    input  logic [15:0] a,
    input  logic [15:0] b,
    output logic [15:0] result
);
    logic        sub;
    logic [15:0] sum;

    // One adder does both: a - b = a + ~b + 1
    assign sub = (op == SUB);
    assign sum = a + (b ^ {16{sub}}) + {15'b0, sub};

    always_comb begin
        case (op)
            ADD, SUB, ADDI, LD, ST: result = sum;
            AND:                    result = a & b;
            OR:                     result = a | b;
            XOR:                    result = a ^ b;
            default:                result = 16'b0;
        endcase
    end
endmodule
