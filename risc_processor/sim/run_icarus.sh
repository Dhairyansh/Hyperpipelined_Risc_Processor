#!/bin/sh
# Runs both testbenches with Icarus Verilog 12 or newer.
cd "$(dirname "$0")/.." || exit 1
mkdir -p sim/build
for tb in tb_cpu_superscalar_10stage tb_benchmarks; do
    iverilog -g2012 -o sim/build/$tb -c sim/rtl_files.f tb/$tb.sv || exit 1
    vvp sim/build/$tb "$@" || exit 1
done
