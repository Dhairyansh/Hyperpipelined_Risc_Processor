`timescale 1ns/1ps

// ============================================================================
// instruction_memory: 256 packets of two instructions
// Registered read, so it fits in block RAM. The write port loads a program.
// ============================================================================
module instruction_memory (
    input  logic        clk,

    input  logic        prog_we,
    input  logic [7:0]  prog_addr,
    input  logic [31:0] prog_data,      // {lane 1, lane 0}

    input  logic        read_en,
    input  logic [7:0]  pc,
    output logic [15:0] inst0,
    output logic [15:0] inst1
);
    (* ramstyle = "no_rw_check" *) logic [15:0] lane0 [0:255];
    (* ramstyle = "no_rw_check" *) logic [15:0] lane1 [0:255];

    always @(posedge clk) begin
        if (prog_we) begin
            lane0[prog_addr] <= prog_data[15:0];
            lane1[prog_addr] <= prog_data[31:16];
        end
        if (read_en) begin
            inst0 <= lane0[pc];
            inst1 <= lane1[pc];
        end
    end
endmodule
