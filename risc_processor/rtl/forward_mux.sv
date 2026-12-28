`timescale 1ns/1ps

// ============================================================================
// forward_mux: picks one operand value using a one-hot select from
// forward_select (combinational)
// ============================================================================
module forward_mux
    import cpu_pkg::*;
(
    input  logic [8:0]  sel,
    input  logic [15:0] operand,
    input  data_t       ex_result,
    input  data_t       mem_result,
    input  data_t       load_data,
    input  data_t       wb_result,
    output logic [15:0] value
);
    assign value = ({16{sel[0]}} & ex_result[1])  | ({16{sel[1]}} & ex_result[0])
                 | ({16{sel[2]}} & mem_result[1]) | ({16{sel[3]}} & load_data[1])
                 | ({16{sel[4]}} & mem_result[0]) | ({16{sel[5]}} & load_data[0])
                 | ({16{sel[6]}} & wb_result[1])  | ({16{sel[7]}} & wb_result[0])
                 | ({16{sel[8]}} & operand);
endmodule
