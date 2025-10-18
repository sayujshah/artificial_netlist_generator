#!/usr/bin/env bash
# ============================================================================ #
# Parallel Artificial Netlist Generator Automation Script
#
# Purpose:
#   Generate multiple random Verilog netlists in parallel using OpenROAD's
#   Artificial Netlist Generator (ANG). This script randomizes key parameters
#   for each netlist, runs multiple jobs concurrently, and organizes all
#   output (Verilog, specs, logs, TCL scripts) into structured directories.
#
# Usage:
#   ./scripts/generate_parallel_netlists.sh [START_INDEX] [NUM_CIRCUITS]
#
#   START_INDEX   - (optional) starting circuit index (default: 1)
#   NUM_CIRCUITS  - (optional) number of circuits to generate (default: 100)
#
# Example:
#   ./scripts/generate_parallel_netlists.sh 500 2000
#
# Environment Variables (optional):
#   OPENROAD_BIN - path to the OpenROAD binary
#   TECH_LEF     - path to the tech LEF file
#   CELL_LIST    - path to the cell list file
#
# Optionally adjust randomized parameter ranges below
#
# ============================================================================ #

set -euo pipefail

# ----------- Configuration (override with env vars or CLI) ------------------ #

OPENROAD_BIN="${OPENROAD_BIN:-./build/src/openroad}"
TECH_LEF="${TECH_LEF:-./test/nangate45/tech_lef/NangateOpenCellLibrary_revised.lef}"
CELL_LIST="${CELL_LIST:-./test/nangate45/onlyUseCell.list}"

OUT_DIR="./generated_verilog"
SPEC_DIR="./generated_specs"
LOG_DIR="./generated_logs"
TCL_DIR="./generated_tcl"

# CLI args: start index and number of circuits
START_INDEX=${1:-1}
NUM_CIRCUITS=${2:-100}
END_INDEX=$((START_INDEX + NUM_CIRCUITS - 1))

# Parallel jobs = number of CPU cores
NUM_JOBS=$(nproc)

# Create directories if missing
mkdir -p "$OUT_DIR" "$SPEC_DIR" "$LOG_DIR" "$TCL_DIR"

echo "==============================================================="
echo " Artificial Netlist Generation"
echo "---------------------------------------------------------------"
echo " Start index        : $START_INDEX"
echo " Number of circuits : $NUM_CIRCUITS"
echo " Parallel jobs      : $NUM_JOBS"
echo "==============================================================="

TOTAL_START=$(date +%s)

# -------------------------- Generation Function ---------------------------- #

generate_circuit() {
    local i=$1
    local START_TIME=$(date +%s)
    echo "[$i] Generating circuit..."

    # Randomized parameters
    local NUM_INSTS=$((RANDOM % 9001 + 1000))                                                    # 1000–10000
    local NUM_IOS=$(( (NUM_INSTS + 9) / 10 ))                                                    # ~10% of NUM_INSTS
    local COMB_RATIO=$(awk -v r=$RANDOM 'BEGIN{srand(r); printf("%.2f", 0.75+rand()*0.20)}')     # 0.75–0.95
    local AVG_NET_DEGREE=$(awk -v r=$RANDOM 'BEGIN{srand(r); printf("%.2f", 2.5+rand()*1.5)}')   # 2.5–4.0
    local AVG_BBOX=$(awk -v r=$RANDOM 'BEGIN{srand(r); printf("%.2f", 0.1+rand()*1.9)}')         # 0.1–2.0
    local AVG_TOPO_ORDER=$(awk -v r=$RANDOM 'BEGIN{srand(r); printf("%.2f", 5.0+rand()*10.0)}')  # 5–15

    # File paths
    local SPEC_FILE="$SPEC_DIR/spec_${i}.spec"
    local VERILOG_FILE="$OUT_DIR/circuit_${i}.v"
    local LOG_FILE="$LOG_DIR/run_${i}.log"
    local TCL_FILE="$TCL_DIR/run_${i}.tcl"

    # TCL flow generation
    cat <<EOF > "$TCL_FILE"
read_lef $TECH_LEF

artnetgen_create_spec \\
    -num_insts $NUM_INSTS \\
    -num_primary_ios $NUM_IOS \\
    -comb_ratio $COMB_RATIO \\
    -avg_net_degree $AVG_NET_DEGREE \\
    -avg_bbox $AVG_BBOX \\
    -avg_topo_order $AVG_TOPO_ORDER \\
    -cell_list $CELL_LIST \\
    -out_file $SPEC_FILE

artnetgen_init -top_module circuit_${i} -spec_file $SPEC_FILE -verbose 6
artnetgen_run
artnetgen_write_verilog -out_file $VERILOG_FILE

exit
EOF

    # Run ANG via OpenROAD
    if "$OPENROAD_BIN" -exit "$TCL_FILE" > "$LOG_FILE" 2>&1; then
        if grep -q "[PROC] End Write Verilog" "$LOG_FILE"; then
            local END_TIME=$(date +%s)
            local ELAPSED=$((END_TIME - START_TIME))
            echo "[$i] Done -> $VERILOG_FILE | Time: ${ELAPSED}s"
        else
            echo "[$i] Failed (unexpected output). Check $LOG_FILE"
        fi
    else
        echo "[$i] Failed to run OpenROAD. Check $LOG_FILE"
    fi
}

export -f generate_circuit
export OPENROAD_BIN TECH_LEF CELL_LIST OUT_DIR SPEC_DIR LOG_DIR TCL_DIR

# ------------------------ Parallel Generation Loop ------------------------- #

seq "$START_INDEX" "$END_INDEX" | xargs -P "$NUM_JOBS" -n 1 -I{} bash -c 'generate_circuit "$@"' _ {}

# ----------------------------- Summary ------------------------------------ #

TOTAL_END=$(date +%s)
TOTAL_ELAPSED=$((TOTAL_END - TOTAL_START))

echo "==============================================================="
echo "All attempted netlists processed."
echo "Specs     : $SPEC_DIR"
echo "Verilog   : $OUT_DIR"
echo "Logs      : $LOG_DIR"
echo "TCL files : $TCL_DIR"
echo "Total runtime: ${TOTAL_ELAPSED}s"
echo "==============================================================="
