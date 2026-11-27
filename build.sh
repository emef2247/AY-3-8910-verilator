#!/bin/bash
# Build the psg_sim Verilator harness.
set -e
cd "$(dirname "$0")"
mkdir -p build
verilator --cc --exe --build --exe --build -O2 -CFLAGS "-O2" \
    --top-module psg --Mdir build/obj_dir -o psg_sim \
    "$PWD/rtl/psg.v" "$PWD/src/main.cpp"
echo "built build/obj_dir/psg_sim"
