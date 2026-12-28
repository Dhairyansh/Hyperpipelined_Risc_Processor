# Target clock: 10 ns = 100 MHz (a stretch goal, so that Quartus keeps optimising)
create_clock -name clk -period 10.000 [get_ports clk]
derive_clock_uncertainty

# Do not time the board-level pins, only the paths inside the CPU
set_false_path -from [all_inputs]
set_false_path -to   [all_outputs]
