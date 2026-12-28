# Questa script. In Questa, first use File > Change Directory to open this sim
# folder, then type:
#   do run_questa.do                 -> correctness tests and Fibonacci
#   do run_questa.do tb_benchmarks   -> seven benchmarks

set TB tb_cpu_superscalar_10stage
if {$argc > 0} { set TB $1 }

if {![file exists ../rtl/cpu_pkg.sv]} {
    echo "Please change directory to the project's sim folder first."
    return
}

quit -sim
if {[file exists work]} { vdel -all -lib work }
vlib work

# cpu_pkg must be compiled first, so the order comes from rtl_files.f
set f [open rtl_files.f]
foreach src [split [string trim [read $f]] "\n"] { vlog -sv ../[string trim $src] }
close $f
vlog -sv ../tb/$TB.sv

# +acc keeps internal signals visible; "-onfinish stop" keeps the window open
vsim -voptargs=+acc -onfinish stop work.$TB

if {![batch_mode]} {
    set D /$TB/dut
    add wave -divider Control
    add wave $D/clk $D/reset $D/cpu_halted
    add wave -radix unsigned $D/pc
    add wave -divider "Stall, split, flush"
    add wave $D/stall $D/split_stall $D/redirect
    add wave -divider "Pipeline contents"
    add wave $D/id1 $D/id2 $D/iss $D/ex $D/mem $D/wb
    add wave -divider Results
    add wave -radix unsigned $D/ex_result $D/u_regfile/regs $D/u_dmem/mem
    add wave -divider Counters
    add wave -radix unsigned $D/u_counters/cycle_count $D/u_counters/retired_count
    add wave -radix unsigned $D/u_counters/stall_count $D/u_counters/split_count $D/u_counters/flush_count
    add wave $D/u_counters/CPI $D/u_counters/IPC
}

run -all
if {![batch_mode]} { wave zoom full }
