`timescale 1ns/1ps

// ============================================================================
// forward_select: where should one operand come from? (combinational)
//
// It runs one cycle before the value is used. Instructions now in ISS, EX and
// MEM will be in EX, MEM and WB by then. The newest match wins, and lane 1 is
// newer than lane 0. The result is one-hot:
//   0: EX lane 1      1: EX lane 0
//   2: MEM lane 1     3: MEM lane 1, loaded data
//   4: MEM lane 0     5: MEM lane 0, loaded data
//   6: WB lane 1      7: WB lane 0
//   8: no forwarding, use the operand already held
// ============================================================================
module forward_select
    import cpu_pkg::*;
(
    input  logic [2:0] source,
    input  logic       used,            // the operand really is a register
    input  logic       advancing,       // 0 in a stall: a bubble enters EX
    input  packet_t    iss,
    input  packet_t    ex,
    input  packet_t    mem,
    output logic [8:0] sel
);
    logic iss1, iss0, ex1, ex0, mem1, mem0;     // which instructions match
    logic ex1_load, ex0_load;

    assign iss1 = iss[1].valid && iss[1].writes_rd && (iss[1].rd == source) && advancing;
    assign iss0 = iss[0].valid && iss[0].writes_rd && (iss[0].rd == source) && advancing;
    assign ex1  = ex[1].valid  && ex[1].writes_rd  && (ex[1].rd  == source);
    assign ex0  = ex[0].valid  && ex[0].writes_rd  && (ex[0].rd  == source);
    assign mem1 = mem[1].valid && mem[1].writes_rd && (mem[1].rd == source);
    assign mem0 = mem[0].valid && mem[0].writes_rd && (mem[0].rd == source);

    assign ex1_load = ex[1].is_load;
    assign ex0_load = ex[0].is_load;

    always_comb begin
        if (!used || (source == 3'd0)) sel = 9'h100;
        else if (iss1)                 sel = 9'h001;
        else if (iss0)                 sel = 9'h002;
        else if (ex1)                  sel = ex1_load ? 9'h008 : 9'h004;
        else if (ex0)                  sel = ex0_load ? 9'h020 : 9'h010;
        else if (mem1)                 sel = 9'h040;
        else if (mem0)                 sel = 9'h080;
        else                           sel = 9'h100;
    end
endmodule
