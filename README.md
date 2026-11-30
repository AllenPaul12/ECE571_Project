@'
# ECE 571 Final Project - Parameterized Synchronous FIFO

Group 1: Allen Harrison Paul, Gayathiri Subramani

Parameterized (DATA_WIDTH, DEPTH) synchronous FIFO in SystemVerilog with a
self-checking testbench: directed + constrained-random tests, queue-based
scoreboard, SVA assertions, and functional coverage.

## Structure
| Folder | Contents |
|--------|----------|
| `RTL/` | `sync_fifo.sv` - FIFO design |
| `TB/`  | `tb_synch_fifo.sv` - testbench |
| `SIM/` | `run.do` - Questa/ModelSim compile, run and coverage script |
| `docs/`| Testbench pseudocode and proposal |

## Running the simulation (Questa/ModelSim)
```
cd SIM
vsim -do run.do        # GUI with waveforms
vsim -c -do run.do     # batch mode
```
A passing run prints `RESULT: PASS` and the functional coverage percentage.
Coverage reports are written to `SIM/`. To test other configurations, change
`DEPTH` / `DATA_WIDTH` at the top of `run.do`.
'@ | Set-Content README.md -Encoding ascii

