# =============================================================================
# run.do - compile, simulate, and report coverage for the sync_fifo testbench
# ECE 571 Final Project - Group 1 (Parameterized Synchronous FIFO)
# Tool : Questa / ModelSim
#
# Usage (works from any of these locations):
#   * repo SIM/ folder   :  cd SIM ; vsim -c -do run.do
#   * repo root folder   :  vsim -c -do SIM/run.do
#   * flat folder        :  sync_fifo.sv + tb_synch_fifo.sv + run.do together
# GUI :  vsim -do run.do        Batch :  vsim -c -do run.do
#
# @author: Allen Paul
# =============================================================================

# ---------------- User settings ----------------
set TOP        fifo_tb
set DEPTH      4          ;# try 8 or 16 to check parameterization
set DATA_WIDTH 8          ;# try 16 or 32 as well
set TOGGLE     0          ;# 1 = also collect toggle coverage on the DUT

# ---------------- Locate source files ----------------
if       {[file exists ../RTL/sync_fifo.sv]} {
    set DUT_FILE ../RTL/sync_fifo.sv ; set TB_FILE ../TB/tb_synch_fifo.sv   ;# run from SIM/
} elseif {[file exists RTL/sync_fifo.sv]} {
    set DUT_FILE RTL/sync_fifo.sv    ; set TB_FILE TB/tb_synch_fifo.sv      ;# run from repo root
} else {
    set DUT_FILE sync_fifo.sv        ; set TB_FILE tb_synch_fifo.sv         ;# flat folder
}
if {![file exists $DUT_FILE] || ![file exists $TB_FILE]} {
    error "Cannot find $DUT_FILE and/or $TB_FILE. Run from SIM/, the repo root, or a folder containing both files."
}
echo "Using DUT: $DUT_FILE   TB: $TB_FILE   (DEPTH=$DEPTH, DATA_WIDTH=$DATA_WIDTH)"

# ---------------- Clean start ----------------
catch {quit -sim}
if {[file exists work]} { vdel -lib work -all }
vlib work
vmap work work

# ---------------- Compile (DUT first, then testbench) ----------------
# +cover=bcesf : branch, condition, expression, statement, FSM code coverage (DUT)
set COVER bcesf
if {$TOGGLE} { append COVER t }
vlog -sv -work work +cover=$COVER $DUT_FILE
vlog -sv -work work $TB_FILE

# ---------------- Elaborate / start simulation ----------------
# -onfinish stop keeps the simulation loaded after $finish so coverage can be reported
vsim -voptargs=+acc -coverage -assertdebug -onfinish stop \
     -GDEPTH=$DEPTH -GDATA_WIDTH=$DATA_WIDTH \
     work.$TOP

# ---------------- Waveforms (GUI only) ----------------
if {![batch_mode]} {
    add wave -noupdate -divider {Clock / Reset}
    add wave -noupdate /$TOP/clk
    add wave -noupdate /$TOP/rst

    add wave -noupdate -divider {DUT Inputs}
    add wave -noupdate /$TOP/wr_en
    add wave -noupdate /$TOP/rd_en
    add wave -noupdate -radix hex /$TOP/wr_data

    add wave -noupdate -divider {DUT Outputs}
    add wave -noupdate -radix hex /$TOP/rd_data
    add wave -noupdate /$TOP/full
    add wave -noupdate /$TOP/empty

    add wave -noupdate -divider {DUT Internals}
    add wave -noupdate -radix unsigned /$TOP/dut/wr_ptr
    add wave -noupdate -radix unsigned /$TOP/dut/rd_ptr
    add wave -noupdate -radix unsigned /$TOP/dut/count

    add wave -noupdate -divider {Scoreboard}
    add wave -noupdate -radix hex      /$TOP/exp_rd_data
    add wave -noupdate -radix hex      /$TOP/expected_queue
    add wave -noupdate -radix unsigned /$TOP/error_count
    add wave -noupdate -radix unsigned /$TOP/transaction_count

    configure wave -namecolwidth 220
    configure wave -valuecolwidth 80
    configure wave -timelineunits ns
}

# ---------------- Run ----------------
run -all

# ---------------- Coverage reports ----------------
coverage save fifo_tb.ucdb
coverage report -summary
coverage report -detail -cvg -output cov_functional.txt
coverage report -detail -code $COVER -output cov_code.txt
echo "Reports written: cov_functional.txt, cov_code.txt, fifo_tb.ucdb"

# ---------------- Wrap up ----------------
if {[batch_mode]} {
    quit -f
} else {
    wave zoom full
}
