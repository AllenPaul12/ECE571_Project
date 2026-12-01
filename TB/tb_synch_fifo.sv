//==============================================================================
// ECE 571 - Parameterized Synchronous FIFO : Testbench
// Group 1 (Allen Paul, Gayathiri Subramani)
//
// Implements the group's low-level pseudocode (tb_lowlevel.txt):
//   parameters/signals -> clock & reset -> driver tasks -> monitor/scoreboard
//   -> assertions -> functional coverage -> main test sequence (steps 1-7)
//
// Spec being checked (group's design-choices table):
//   Reset: synchronous, active high -> empty, count 0, pointers 0, rd_data 0
//   Registered read (rd_data updates just after the clock edge)
//   Write when full  : rejected          Read when empty : rejected, rd_data holds
//   Simultaneous rd/wr: partly filled -> both accepted
//                       full          -> read accepted, write rejected
//                       empty         -> write accepted, read rejected
//   (full/empty are the values BEFORE the clock edge)
//
// Timing convention: drivers change inputs at negedge and release them 
// 1 time-unit after the posedge, so every driver task returns
// just AFTER the clock edge it used. DUT outputs are therefore settled when a
// driver returns and can be checked immediately.
//
// @author: Allen Paul
//==============================================================================

`timescale 1ns/1ps
//------------------------------------------------------------------------------
// Constrained-random operation (pseudocode step 6)
//------------------------------------------------------------------------------
class fifo_txn;
  typedef enum {IDLE, WRITE, READ, SIMUL_RW} op_e;

  rand op_e       op_type;
  rand bit [31:0] rand_data;                  // truncated to DATA_WIDTH when used

  // Weights (%) - default mix is the one in the pseudocode
  int unsigned w_idle = 10, w_wr = 35, w_rd = 35, w_sim = 20;

  constraint c_op {
    op_type dist { IDLE := w_idle, WRITE := w_wr, READ := w_rd, SIMUL_RW := w_sim };
  }
endclass

module fifo_tb;

  // ==========================================================================
  // PARAMETERS & SIGNALS
  // ==========================================================================
  parameter int DATA_WIDTH      = 8;
  parameter int DEPTH           = 4;      // spec table / RTL default (try 16 too)
  parameter int CLK_PERIOD      = 10;     // ns
  parameter int N_RANDOM        = 1000;   // ops in the main random test
  parameter bit CHECK_INTERNALS = 1;      // white-box checks on dut.wr_ptr/rd_ptr/count

  logic                  clk = 0;
  logic                  rst;
  logic                  wr_en;
  logic                  rd_en;
  logic [DATA_WIDTH-1:0] wr_data;
  logic [DATA_WIDTH-1:0] rd_data;
  logic                  full;
  logic                  empty;

  // Reference model / scoreboard state
  logic [DATA_WIDTH-1:0] expected_queue[$];
  logic [DATA_WIDTH-1:0] exp_rd_data = '0;   // what rd_data must show right now
  int unsigned error_count       = 0;
  int unsigned transaction_count = 0;        // accepted reads checked
  int unsigned write_count       = 0;        // accepted writes
  int unsigned check_count       = 0;
  bit          seen_reset        = 0;

  // ---------------- DUT ----------------
  sync_fifo #(.DATA_WIDTH(DATA_WIDTH), .DEPTH(DEPTH)) dut (
    .clk(clk), .rst(rst),
    .wr_en(wr_en), .rd_en(rd_en), .wr_data(wr_data),
    .rd_data(rd_data), .full(full), .empty(empty)
  );

  initial begin
    $dumpfile("fifo_tb.vcd");
    $dumpvars(0, fifo_tb);
  end

  // Watchdog
  initial begin
    #(CLK_PERIOD * 1000000);
    $display("[%0t] ERROR: watchdog timeout", $time);
    $finish;
  end

  task automatic log_error(string m);
    error_count++;
    $display("[%0t] ERROR: %s", $time, m);
  endtask

  function automatic logic [DATA_WIDTH-1:0] random_data();
    return $urandom;
  endfunction

  // ==========================================================================
  // CLOCK & RESET GENERATION
  // ==========================================================================
  initial begin : clock_generator
    clk = 0;
    forever #(CLK_PERIOD/2) clk = ~clk;
  end

  // Immediate checks used by the directed tests (call right after a driver task)
  task automatic check_flags(bit exp_full, bit exp_empty, string tag);
    check_count++;
    if (full !== exp_full || empty !== exp_empty)
      log_error($sformatf("%s: full=%b empty=%b, expected full=%b empty=%b",
                          tag, full, empty, exp_full, exp_empty));
  endtask

  task automatic check_rd(logic [DATA_WIDTH-1:0] exp, string tag);
    check_count++;
    if (rd_data !== exp)
      log_error($sformatf("%s: rd_data=0x%0h, expected 0x%0h", tag, rd_data, exp));
  endtask

  // Synchronous active-high reset. Changes happen at negedge / posedge+1 so the
  // DUT never sees a race on rst.
  task automatic apply_reset(int cycles = 3);
    @(negedge clk);
    rst     = 1;
    wr_en   = 0;
    rd_en   = 0;
    wr_data = '0;
    repeat (cycles) @(posedge clk);
    #1 rst  = 0;
    @(posedge clk);
    #1;
    // Verify post-reset state (queue is cleared by the scoreboard)
    check_flags(0, 1, "post-reset");
    check_rd('0,      "post-reset rd_data");
  endtask

  // ==========================================================================
  // DRIVER TASKS (each task = exactly one clock cycle)
  // ==========================================================================
  task automatic drive_write(input logic [DATA_WIDTH-1:0] data);
    @(negedge clk);
    wr_en   = 1;
    rd_en   = 0;
    wr_data = data;
    @(posedge clk);
    #1 wr_en = 0;
  endtask

  task automatic drive_read();
    @(negedge clk);
    wr_en = 0;
    rd_en = 1;
    @(posedge clk);
    #1 rd_en = 0;
  endtask

  task automatic drive_simultaneous_rw(input logic [DATA_WIDTH-1:0] data);
    @(negedge clk);
    wr_en   = 1;
    rd_en   = 1;
    wr_data = data;
    @(posedge clk);
    #1 begin wr_en = 0; rd_en = 0; end
  endtask

  task automatic drive_idle();
    @(negedge clk);
    wr_en = 0;
    rd_en = 0;
    @(posedge clk);
    #1;
  endtask

  // ==========================================================================
  // MONITOR & SELF-CHECKING SCOREBOARD
  //   Part 1 (posedge): update the reference model from PRE-edge values.
  //   Part 2 (negedge): once the DUT has settled, compare outputs to the model.
  // ==========================================================================
  bit  write_accepted, read_accepted;
  int  wr_ptr_m = 0, rd_ptr_m = 0;           // model pointers (wrap coverage + white-box)
  bit  wr_wrap, rd_wrap;
  int  occ_pre;                              // model occupancy before this edge

  // ---------------- Functional coverage ----------------
  covergroup fifo_cg;
    option.per_instance = 1;

    CP_WR_EN : coverpoint wr_en;
    CP_RD_EN : coverpoint rd_en;
    CP_FULL  : coverpoint full;
    CP_EMPTY : coverpoint empty;

    CP_OCC : coverpoint occ_pre {
      bins empty_b      = {0};
      bins almost_empty = {1};
      bins partial      = {[1:DEPTH-1]};
      bins almost_full  = {DEPTH-1};
      bins full_b       = {DEPTH};
    }

    // Cross coverage for corner cases (from pseudocode)
    CROSS_OPS   : cross CP_WR_EN, CP_RD_EN;      // Simultaneous R/W
    CROSS_FULL  : cross CP_WR_EN, CP_FULL;       // Write when full
    CROSS_EMPTY : cross CP_RD_EN, CP_EMPTY;      // Read when empty

    // Additional corner cases from the spec table
    CP_SIMUL    : coverpoint (wr_en && rd_en) { bins both = {1}; }
    CROSS_SIMUL_OCC : cross CP_SIMUL, CP_OCC;    // simul rd/wr at empty/partial/full

    CP_OVF : coverpoint (wr_en && full  && !rd_en) { bins attempted = {1}; }
    CP_UNF : coverpoint (rd_en && empty && !wr_en) { bins attempted = {1}; }

    CP_WR_WRAP : coverpoint wr_wrap { bins wrapped = {1}; }   // write pointer wrapped
    CP_RD_WRAP : coverpoint rd_wrap { bins wrapped = {1}; }   // read pointer wrapped

    CP_RST : coverpoint rst { bins asserted = {1}; }
  endgroup

  fifo_cg cg = new();

  // ---- Part 1: reference model update ----
  always @(posedge clk) begin : monitor_and_scoreboard
    occ_pre = expected_queue.size();
    wr_wrap = 0;
    rd_wrap = 0;

    if (rst) begin
      expected_queue.delete();
      exp_rd_data = '0;
      wr_ptr_m    = 0;
      rd_ptr_m    = 0;
      seen_reset  = 1;
    end
    else if (seen_reset) begin
      // Sample pre-edge flag states to decide whether operations are accepted
      read_accepted  = (rd_en == 1) && (empty == 0);
      write_accepted = (wr_en == 1) && (full  == 0);

      if (read_accepted) begin
        if (expected_queue.size() == 0)
          log_error("DUT accepted a read but reference queue is empty");
        else begin
          exp_rd_data = expected_queue.pop_front();   // rd_data updates after this edge
          transaction_count++;
          rd_ptr_m = (rd_ptr_m + 1) % DEPTH;
          if (rd_ptr_m == 0) rd_wrap = 1;
        end
      end
      // no accepted read -> exp_rd_data keeps its previous value (rd_data must hold)

      if (write_accepted) begin
        expected_queue.push_back(wr_data);
        write_count++;
        wr_ptr_m = (wr_ptr_m + 1) % DEPTH;
        if (wr_ptr_m == 0) wr_wrap = 1;
      end
    end

    cg.sample();     // sampled here (not @(posedge clk)) so model variables are race-free
  end

  // ---- Part 2: output checks after every edge ----
  always @(negedge clk) begin : output_checker
    if (seen_reset) begin
      check_count += 3;
      if (rd_data !== exp_rd_data)
        log_error($sformatf("Data mismatch! Expected: %h, Got: %h", exp_rd_data, rd_data));
      if (empty !== (expected_queue.size() == 0))
        log_error($sformatf("Flag error: queue size %0d but empty=%b",
                            expected_queue.size(), empty));
      if (full !== (expected_queue.size() == DEPTH))
        log_error($sformatf("Flag error: queue size %0d but full=%b",
                            expected_queue.size(), full));
    end
  end

  // ==========================================================================
  // CONCURRENT ASSERTIONS
  // ==========================================================================
  no_full_and_empty_simultaneously : assert property (@(posedge clk)
    disable iff (rst !== 1'b0) !(full && empty))
    else $error("A: full and empty both asserted");

  pointer_stability_on_overflow : assert property (@(posedge clk)
    disable iff (rst !== 1'b0) (full && wr_en && !rd_en) |=> full)
    else $error("A: write while full was not rejected");

  pointer_stability_on_underflow : assert property (@(posedge clk)
    disable iff (rst !== 1'b0) (empty && rd_en && !wr_en) |=> empty)
    else $error("A: read while empty was not rejected");

  // Reset state
  reset_state : assert property (@(posedge clk)
    rst |=> (empty && !full && rd_data == '0))
    else $error("A: wrong state after reset");

  // Outputs never X/Z after reset
  outputs_known : assert property (@(posedge clk)
    disable iff (rst !== 1'b0) !$isunknown({full, empty, rd_data}))
    else $error("A: output is X/Z");

  // rd_data only changes after an accepted read (holds on read-when-empty)
  rd_data_holds : assert property (@(posedge clk)
    disable iff (rst !== 1'b0) !(rd_en && !empty) |=> $stable(rd_data))
    else $error("A: rd_data changed without an accepted read");

  // Flags don't move when idle
  idle_stable : assert property (@(posedge clk)
    disable iff (rst !== 1'b0) (!wr_en && !rd_en) |=> ($stable(full) && $stable(empty)))
    else $error("A: flags changed with no read/write");

  // Simultaneous read/write rows of the spec table
  simul_on_empty : assert property (@(posedge clk)
    disable iff (rst !== 1'b0) (empty && wr_en && rd_en) |=> !empty)
    else $error("A: simul rd/wr on empty: write not accepted");

  simul_on_full : assert property (@(posedge clk)
    disable iff (rst !== 1'b0) (full && wr_en && rd_en) |=> !full)
    else $error("A: simul rd/wr on full: read not accepted");

  simul_partly_filled : assert property (@(posedge clk)
    disable iff (rst !== 1'b0)
    (!full && !empty && wr_en && rd_en) |=> (full == $past(full) && empty == $past(empty)))
    else $error("A: occupancy changed on simul rd/wr while partly filled");

  // ---- White-box checks on RTL internals (sync_fifo: wr_ptr, rd_ptr, count) ----
  generate if (CHECK_INTERNALS) begin : g_internal
    a_reset_internals : assert property (@(posedge clk) rst |=>
      (dut.wr_ptr == '0 && dut.rd_ptr == '0 && dut.count == '0))
      else $error("A: pointers/count not zero after reset");

    always @(negedge clk) begin
      if (seen_reset) begin
        check_count += 3;
        if (dut.count !== expected_queue.size())
          log_error($sformatf("dut.count=%0d but queue size=%0d", dut.count, expected_queue.size()));
        if (dut.wr_ptr !== wr_ptr_m)
          log_error($sformatf("dut.wr_ptr=%0d but model=%0d", dut.wr_ptr, wr_ptr_m));
        if (dut.rd_ptr !== rd_ptr_m)
          log_error($sformatf("dut.rd_ptr=%0d but model=%0d", dut.rd_ptr, rd_ptr_m));
      end
    end
  end endgenerate

  // ==========================================================================
  // CONSTRAINED-RANDOM RUNNER (pseudocode step 6)
  // ==========================================================================
  task automatic run_random(string name, int unsigned w_idle, int unsigned w_wr,
                            int unsigned w_rd, int unsigned w_sim, int unsigned n,
                            bit with_resets = 0);
    fifo_txn t = new();
    t.w_idle = w_idle; t.w_wr = w_wr; t.w_rd = w_rd; t.w_sim = w_sim;
    $display("[%0t] TEST: random '%s' (%0d ops%s)", $time, name, n,
             with_resets ? ", random resets" : "");
    repeat (n) begin
      if (!t.randomize()) log_error("randomize() failed");
      case (t.op_type)
        fifo_txn::IDLE     : drive_idle();
        fifo_txn::WRITE    : drive_write(t.rand_data[DATA_WIDTH-1:0]);
        fifo_txn::READ     : drive_read();
        fifo_txn::SIMUL_RW : drive_simultaneous_rw(t.rand_data[DATA_WIDTH-1:0]);
      endcase
      if (with_resets && $urandom_range(0, 49) == 0)
        apply_reset(1 + $urandom_range(0, 2));
    end
  endtask

  // ==========================================================================
  // MAIN TEST SEQUENCER (DIRECTED & CONSTRAINED-RANDOM)
  // ==========================================================================
  logic [DATA_WIDTH-1:0] held, d;

  initial begin : main_test
    rst = 1; wr_en = 0; rd_en = 0; wr_data = '0;

    // 1. Initial reset test
    $display("[%0t] TEST 1: initial reset", $time);
    apply_reset();

    // 2. Directed: fill to capacity & test overflow
    $display("[%0t] TEST 2: fill to capacity + write while full", $time);
    for (int i = 0; i < DEPTH; i++)
      drive_write(random_data());
    check_flags(1, 0, "after fill");
    drive_write(random_data());                 // should be ignored
    drive_write(8'hEE);                         // should be ignored
    check_flags(1, 0, "after write while full");

    // 3. Directed: drain to empty & test underflow (data order checked by scoreboard)
    $display("[%0t] TEST 3: drain to empty + read while empty", $time);
    for (int i = 0; i < DEPTH; i++)
      drive_read();
    check_flags(0, 1, "after drain");
    held = rd_data;                             // last value read
    drive_read();                               // should be ignored
    drive_read();
    check_flags(0, 1, "after read while empty");
    check_rd(held, "rd_data holds on read while empty");

    // 4. Directed: pointer wrap-around & simultaneous read/write
    $display("[%0t] TEST 4: pointer wrap-around + simultaneous rd/wr", $time);
    for (int i = 0; i <= DEPTH/2; i++)
      drive_write(random_data());
    repeat (DEPTH * 2)
      drive_simultaneous_rw(random_data());     // forces pointers past DEPTH boundary
    check_flags(0, 0, "after wrap-around streaming");

    // 4b. Directed: each simultaneous read/write row of the spec table
    $display("[%0t] TEST 4b: simultaneous rd/wr on empty / partly filled / full", $time);
    while (empty == 0) drive_read();

    //   (a) empty: write accepted, read rejected
    d = random_data();
    drive_simultaneous_rw(d);
    check_flags(0, 0, "simul on empty");
    drive_read();
    check_rd(d, "simul on empty: written item readable later");
    check_flags(0, 1, "simul on empty: drained");

    //   (b) partly filled: both accepted, occupancy unchanged
    repeat (DEPTH/2) drive_write(random_data());
    repeat (DEPTH + 1) drive_simultaneous_rw(random_data());
    check_flags(0, 0, "simul partly filled");
    while (empty == 0) drive_read();

    //   (c) full: read accepted, write rejected
    repeat (DEPTH) drive_write(random_data());
    check_flags(1, 0, "before simul on full");
    drive_simultaneous_rw(8'hDD);
    check_flags(0, 0, "simul on full (read accepted, write rejected)");
    while (empty == 0) drive_read();            // 0xDD must NOT show up (scoreboard)

    // Repeated full <-> empty cycling
    repeat (3) begin
      repeat (DEPTH) drive_write(random_data());
      repeat (DEPTH) drive_read();
    end
    check_flags(0, 1, "full/empty cycling");

    // 5. Mid-operation reset test
    $display("[%0t] TEST 5: mid-operation reset", $time);
    drive_write(8'hA5);
    repeat (DEPTH - 1) drive_write(random_data());
    drive_read();                               // rd_data = 0xA5 (non-zero before reset)
    check_rd(8'hA5, "pre-reset rd_data");
    apply_reset();                              // checks empty, !full, rd_data = 0
    d = random_data();                          // discarded items must not reappear
    drive_write(d);
    drive_read();
    check_rd(d, "first read after reset");
    check_flags(0, 1, "after reset then wr/rd");

    repeat (DEPTH) drive_write(random_data());   // reset while full
    check_flags(1, 0, "before reset-while-full");
    apply_reset();

    // 6. Constrained-random stress tests
    //    (a) the pseudocode mix, (b)/(c) pushed toward full / empty, (d) with resets
    run_random("default mix", 10, 35, 35, 20, N_RANDOM);
    run_random("write-heavy",  5, 60, 15, 20, N_RANDOM/2);
    run_random("read-heavy",   5, 15, 60, 20, N_RANDOM/2);
    run_random("with resets", 10, 35, 35, 20, N_RANDOM/2, 1);

    // 7. Drain remaining items and report
    while (empty == 0) drive_read();
    drive_idle();
    drive_idle();

    $display("\n================ SUMMARY ================");
    $display(" Simulation Complete. Transactions: %0d, Errors: %0d",
             transaction_count, error_count);
    $display(" Accepted writes   : %0d", write_count);
    $display(" Checks performed  : %0d", check_count);
    $display(" Functional Coverage: %0.2f %%", cg.get_inst_coverage());
    if (error_count == 0 && check_count > 0) $display(" RESULT: PASS");
    else                                     $display(" RESULT: FAIL");
    $display("=========================================\n");
    $finish;
  end

endmodule
