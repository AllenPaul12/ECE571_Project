# =============================================================================
# run.do - compile, simulate, and report coverage for the sync_fifo testbench
# Tool : QuestaSim
#
# GUI   :  vsim -do run.do          (or:  do run.do   from the transcript)
# Batch :  vsim -c -do run.do       (quits automatically when finished)
#
# Files (same folder): sync_fifo.sv  fifo_tb.sv
#
# @author: Allen Paul
# =============================================================================

# ---------------- User settings ----------------
set TOP        fifo_tb
set DUT_FILE   ../RTL/sync_fifo.sv
set TB_FILE    ../TB/tb_synch_fifo.sv
set DEPTH      4          ;# try 8 or 16 to test parameterization
set DATA_WIDTH 8          ;# try 16 or 32 as well

# ---------------- Clean start ----------------
catch {quit -sim}
if {[file exists work]} { vdel -lib work -all }
vlib work
vmap work work

# ---------------- Compile (DUT first, then testbench) ----------------
# +cover=bcesf : branch, condition, expression, statement, FSM code coverage (DUT)
vlog -sv -work work +cover=bcesf -lint $DUT_FILE
vlog -sv -work work $TB_FILE

# ---------------- Elaborate / start simulation ----------------
# -onfinish stop keeps the simulation loaded after $finish so coverage can be reported
vsim -voptargs=+acc -coverage -assertdebug -onfinish stop \
     -GDEPTH=$DEPTH -GDATA_WIDTH=$DATA_WIDTH \
     work.$TOP

# ---------------- Waveforms ----------------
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
coverage save -onexit fifo_tb.ucdb
coverage report -summary
coverage report -detail -cvg -file cov_functional.txt
coverage report -detail -code bcesf -file cov_code.txt
echo "Reports written: cov_functional.txt, cov_code.txt, fifo_tb.ucdb"

# ---------------- Wrap up ----------------
if {[batch_mode]} {
    quit -f
} else {
    wave zoom full
}
