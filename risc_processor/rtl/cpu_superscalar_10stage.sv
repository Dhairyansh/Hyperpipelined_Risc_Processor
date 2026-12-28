`timescale 1ns/1ps

// ============================================================================
// cpu_superscalar_10stage: top level
// 16-bit RISC processor, 10 pipeline stages, 2 lanes, in-order issue
//
//   1 IF1   2 IF2 | 3 ID1  | 4 ID2 | 5 RR1  6 RR2  7 ISS | 8 EX    | 9 MEM  10 WB
//   fetch_stage   | decode | split | operand_stage       | execute | memory_stage
//
//   hazard_unit      stalls Stages 1-7 for one cycle when a load is too late
//   forwarding_unit  chooses which newer result each operand comes from
//   split_stage      sends dependent lanes one after the other
//   execute_stage    flushes Stages 1-7 when a branch is taken (7 cycles)
// ============================================================================
module cpu_superscalar_10stage
    import cpu_pkg::*;
(
    input  logic        clk,
    input  logic        reset,          // synchronous, active high

    // Load a program (hold reset high) and read the results. The testbenches
    // may leave these unconnected.
    input  logic        prog_we,
    input  logic [7:0]  prog_addr,
    input  logic [31:0] prog_data,      // {lane 1, lane 0}
    input  logic [7:0]  dbg_addr,       // data memory address, after cpu_halted
    output logic [15:0] dbg_data,       // valid one clock later
    output logic        cpu_halted
);
    // ---------------- Pipeline control ----------------
    logic            stall;             // load-use hazard
    logic            split_stall;       // first cycle of a split
    logic            flush, flush_is_halt;
    logic [7:0]      flush_pc;
    logic            hold_front;        // hold Stages 1-3

    assign hold_front = stall || split_stall;

    // ---------------- Pipeline contents ----------------
    logic [7:0]      pc;
    logic [15:0]     fetch0, fetch1;
    logic            if1_valid;
    logic [1:0]      if2_valid;
    data_t           if2_inst;
    logic [7:0]      if2_pc, id1_pc, id2_pc;
    logic            id2_second_half, iss_second_half;

    packet_t         id1, id2, rr2, iss, ex, mem, wb;
    data_t           reg_a, reg_b, reg_d;
    data_t           iss_a, iss_b, iss_d;
    logic [1:0][7:0] iss_target;
    logic [1:0][8:0] sel_a, sel_b, sel_d;
    data_t           ex_result, ex_store, mem_result, load_data, wb_result;
    logic            we0, we1;
    logic [7:0]      addr0, addr1;
    logic [1:0]      executed, branched;

    // ---------------- Front end: Stages 1-4 ----------------
    instruction_memory u_imem (
        .clk(clk),
        .prog_we(prog_we), .prog_addr(prog_addr), .prog_data(prog_data),
        .read_en(!hold_front), .pc(pc), .inst0(fetch0), .inst1(fetch1));

    fetch_stage u_fetch (
        .clk(clk), .reset(reset), .hold(hold_front),
        .flush(flush), .flush_is_halt(flush_is_halt), .flush_pc(flush_pc),
        .pc(pc), .mem_inst0(fetch0), .mem_inst1(fetch1),
        .if1_valid(if1_valid), .if2_valid(if2_valid), .if2_inst(if2_inst), .if2_pc(if2_pc));

    decode_stage u_decode (
        .clk(clk), .reset(reset), .hold(hold_front), .flush(flush),
        .if2_valid(if2_valid), .if2_inst(if2_inst), .if2_pc(if2_pc),
        .id1(id1), .id1_pc(id1_pc));

    split_stage u_split (
        .clk(clk), .reset(reset), .stall(stall), .flush(flush),
        .id1(id1), .id1_pc(id1_pc),
        .id2(id2), .id2_pc(id2_pc), .id2_second_half(id2_second_half),
        .split_stall(split_stall));

    // ---------------- Operands and issue: Stages 5-7 ----------------
    register_file u_regfile (
        .clk(clk), .reset(reset),
        .read(id2), .value_a(reg_a), .value_b(reg_b), .value_d(reg_d),
        .wb(wb), .wb_result(wb_result));

    operand_stage u_operand (
        .clk(clk), .reset(reset), .stall(stall), .flush(flush),
        .id2(id2), .id2_pc(id2_pc), .id2_second_half(id2_second_half),
        .reg_a(reg_a), .reg_b(reg_b), .reg_d(reg_d),
        .wb(wb), .wb_result(wb_result),
        .rr2(rr2), .iss(iss), .iss_a(iss_a), .iss_b(iss_b), .iss_d(iss_d),
        .iss_target(iss_target), .iss_second_half(iss_second_half));

    hazard_unit u_hazard (
        .clk(clk), .reset(reset), .rr2(rr2), .iss(iss), .stall(stall));

    forwarding_unit u_forward (
        .clk(clk), .reset(reset), .stall(stall),
        .rr2(rr2), .iss(iss), .ex(ex), .mem(mem),
        .sel_a(sel_a), .sel_b(sel_b), .sel_d(sel_d));

    // ---------------- Back end: Stages 8-10 ----------------
    execute_stage u_execute (
        .clk(clk), .reset(reset), .stall(stall),
        .iss(iss), .iss_a(iss_a), .iss_b(iss_b), .iss_d(iss_d), .iss_target(iss_target),
        .sel_a(sel_a), .sel_b(sel_b), .sel_d(sel_d),
        .mem_result(mem_result), .load_data(load_data), .wb_result(wb_result),
        .ex(ex), .ex_result(ex_result), .ex_store(ex_store),
        .flush(flush), .flush_is_halt(flush_is_halt), .flush_pc(flush_pc),
        .executed(executed), .branched(branched));

    memory_stage u_memory (
        .clk(clk), .reset(reset),
        .ex(ex), .ex_result(ex_result), .ex_store(ex_store),
        .halted(cpu_halted), .dbg_addr(dbg_addr),
        .we0(we0), .we1(we1), .addr0(addr0), .addr1(addr1), .load_data(load_data),
        .mem(mem), .mem_result(mem_result), .wb(wb), .wb_result(wb_result));

    data_memory u_dmem (
        .clk(clk),
        .we0(we0), .addr0(addr0), .wdata0(ex_store[0]), .rdata0(load_data[0]),
        .we1(we1), .addr1(addr1), .wdata1(ex_store[1]), .rdata1(load_data[1]));

    performance_counters u_counters (
        .clk(clk), .reset(reset), .wb(wb), .stall(stall),
        .flush(flush), .flush_is_halt(flush_is_halt),
        .iss_second_half(iss_second_half), .executed(executed), .branched(branched),
        .sel_a(sel_a), .sel_b(sel_b), .sel_d(sel_d), .halted(cpu_halted));

    assign dbg_data = load_data[0];

    // ---------------- For waveforms and testbenches only ----------------
    logic [1:0] iss_valid, ex_valid;
    logic       redirect;               // flush, shown while the branch is in EX

    assign iss_valid = {iss[1].valid, iss[0].valid};
    assign ex_valid  = {ex[1].valid, ex[0].valid};

    always @(posedge clk)
        redirect <= flush && !reset;
endmodule
