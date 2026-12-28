`timescale 1ns/1ps

// ============================================================================
// memory_stage: Stage 9 (MEM) and Stage 10 (WB)
//   MEM: drives the data memory; loaded data arrives with the MEM registers
//   WB : final value of each lane, written to the register file
// ============================================================================
module memory_stage
    import cpu_pkg::*;
(
    input  logic        clk,
    input  logic        reset,

    input  packet_t     ex,
    input  data_t       ex_result,
    input  data_t       ex_store,

    input  logic        halted,         // program finished: port 0 is free
    input  logic [7:0]  dbg_addr,       // so it can be read from outside

    output logic        we0,            // data memory ports
    output logic        we1,
    output logic [7:0]  addr0,
    output logic [7:0]  addr1,
    input  data_t       load_data,

    output packet_t     mem,
    output data_t       mem_result,     // ALU result (load data is separate)
    output packet_t     wb,
    output data_t       wb_result
);
    logic store0, store1;

    assign store0 = ex[0].valid && ex[0].is_store && !reset;
    assign store1 = ex[1].valid && ex[1].is_store && !reset;

    // Two stores to one address: lane 1 is younger, so it wins
    assign we0   = store0 && !(store1 && (ex_result[0][7:0] == ex_result[1][7:0]));
    assign we1   = store1;
    assign addr0 = halted ? dbg_addr : ex_result[0][7:0];
    assign addr1 = ex_result[1][7:0];

    always @(posedge clk) begin
        if (reset) begin
            mem        <= {EMPTY, EMPTY};
            wb         <= {EMPTY, EMPTY};
            mem_result <= 32'b0;
            wb_result  <= 32'b0;
        end
        else begin
            // Stage 9: MEM
            mem        <= ex;
            mem_result <= ex_result;

            // Stage 10: WB
            wb           <= mem;
            wb_result[0] <= mem[0].is_load ? load_data[0] : mem_result[0];
            wb_result[1] <= mem[1].is_load ? load_data[1] : mem_result[1];
        end
    end
endmodule
