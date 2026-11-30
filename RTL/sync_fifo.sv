module sync_fifo  // Author: Gayathiri Subramani (gayathis)
// ECE 571 Final Project: Parameterized synchronous FIFO.
// DATA_WIDTH sets the bits per entry. DEPTH sets the number of entries
#(parameter int DATA_WIDTH=8,
int DEPTH=4
)
(
input logic rst,wr_en,rd_en,clk,
input logic [DATA_WIDTH-1:0]wr_data,
output logic [DATA_WIDTH-1:0]rd_data,
output logic full,empty
);
    localparam int PTR_WIDTH   = (DEPTH > 1) ? $clog2(DEPTH) : 1; // Keep the pointer at least one bit wide when DEPTH is 1.
// The occupancy counter must represent every value from 0 through DEPTH
    localparam int COUNT_WIDTH = $clog2(DEPTH + 1);

    logic [DATA_WIDTH-1:0] mem [0:DEPTH-1]; // wr_ptr selects the next write slot. rd_ptr selects the oldest unread entry.
    logic [PTR_WIDTH-1:0] wr_ptr, rd_ptr;
    logic [COUNT_WIDTH-1:0] count;

    assign empty = (count == 0); 	// Derive the empty and full flags from the number of stored entries.
    assign full  = (count == DEPTH);
    
    logic write_accepted, read_accepted;

    assign write_accepted = wr_en && !full; // Accept requests based on occupancy before the rising clock edge
    // With both requests asserted, accept only the read when full and only
    // the write when empty. Accept both when partially filled.
    assign read_accepted  = rd_en && !empty;

    always_ff @(posedge clk) begin
        if (rst) begin 	// Active-high synchronous reset clears the pointers, count, and read output.
            wr_ptr  <= '0;
            rd_ptr  <= '0;
            count   <= '0;
            rd_data <= '0;
        end else begin
            if (write_accepted) begin
                mem[wr_ptr] <= wr_data;
                if (wr_ptr == PTR_WIDTH'(DEPTH - 1)) // Wrap at the last valid slot, including non-power-of-two depths like 3.
                    wr_ptr <= '0;
                else
                    wr_ptr <= wr_ptr + 1'b1;
            end

            if (read_accepted) begin // Register the oldest entry on an accepted read and advance the read pointer.
                rd_data <= mem[rd_ptr];
                if (rd_ptr == PTR_WIDTH'(DEPTH - 1))
                    rd_ptr <= '0;
                else
                    rd_ptr <= rd_ptr + 1'b1;
            end

            if (write_accepted && !read_accepted) // Increment for a write alone and decrement for a read alone.
// Occupancy holds when both operations are accepted or neither is accepted.
                count <= count + 1'b1;
            else if (read_accepted && !write_accepted)
                count <= count - 1'b1;
        end
    end
endmodule
