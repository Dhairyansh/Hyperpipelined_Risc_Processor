`timescale 1ns/1ps

// ============================================================================
// data_memory: 256 words, true dual-port, one port per lane
// Registered read. A lane loads or stores in a given cycle, never both.
// ============================================================================
module data_memory (
    input  logic        clk,

    input  logic        we0,
    input  logic [7:0]  addr0,
    input  logic [15:0] wdata0,
    output logic [15:0] rdata0,

    input  logic        we1,
    input  logic [7:0]  addr1,
    input  logic [15:0] wdata1,
    output logic [15:0] rdata1
);
    logic [15:0] mem [0:255];

    always @(posedge clk) begin
        if (we0) begin
            mem[addr0] <= wdata0;
            rdata0     <= wdata0;
        end
        else
            rdata0 <= mem[addr0];
    end

    always @(posedge clk) begin
        if (we1) begin
            mem[addr1] <= wdata1;
            rdata1     <= wdata1;
        end
        else
            rdata1 <= mem[addr1];
    end
endmodule
