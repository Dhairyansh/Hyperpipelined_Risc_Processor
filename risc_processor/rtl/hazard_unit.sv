`timescale 1ns/1ps

// ============================================================================
// hazard_unit: load-use stall
//
// A packet in ISS must wait one cycle if it needs a value from a load that is
// in EX. The check is made one cycle early, while the packet is in RR2 and the
// load is in ISS, so the stall signal comes from a register.
// ============================================================================
module hazard_unit
    import cpu_pkg::*;
(
    input  logic    clk,
    input  logic    reset,
    input  packet_t rr2,
    input  packet_t iss,
    output logic    stall
);
    logic load_use_next, load_use;

    assign load_use_next =
        (iss[0].is_load && (depends_on(rr2[0], iss[0]) || depends_on(rr2[1], iss[0]))) ||
        (iss[1].is_load && (depends_on(rr2[0], iss[1]) || depends_on(rr2[1], iss[1])));

    always @(posedge clk) begin
        if (reset || stall)
            load_use <= 1'b0;           // one cycle is always enough
        else
            load_use <= load_use_next;
    end

    // A flush empties ISS, which cancels the stall
    assign stall = load_use && (iss[0].valid || iss[1].valid);
endmodule
