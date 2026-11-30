module sync_fifo 
#(parameter int DATA_WIDTH=8,
int DEPTH=4
)
(
input logic rst,wr_en,rd_en,clk,
input logic [DATA_WIDTH-1:0]wr_data,
output logic [DATA_WIDTH-1:0]rd_data,
output logic full,empty
);
    localparam int PTR_WIDTH   = (DEPTH > 1) ? $clog2(DEPTH) : 1;
    localparam int COUNT_WIDTH = $clog2(DEPTH + 1);

    logic [DATA_WIDTH-1:0] mem [0:DEPTH-1];
    logic [PTR_WIDTH-1:0] wr_ptr, rd_ptr;
    logic [COUNT_WIDTH-1:0] count;

    assign empty = (count == 0);
    assign full  = (count == DEPTH);
    
    logic write_accepted, read_accepted;

    assign write_accepted = wr_en && !full;
    assign read_accepted  = rd_en && !empty;

    always_ff @(posedge clk) begin
if (rst) begin
            wr_ptr  <= '0;
            rd_ptr  <= '0;
            count   <= '0;
            rd_data <= '0;
        end else begin
            if (write_accepted) begin
                mem[wr_ptr] <= wr_data;
                if (wr_ptr == PTR_WIDTH'(DEPTH - 1))
                    wr_ptr <= '0;
                else
                    wr_ptr <= wr_ptr + 1'b1;
            end

            if (read_accepted) begin
                rd_data <= mem[rd_ptr];
                if (rd_ptr == PTR_WIDTH'(DEPTH - 1))
                    rd_ptr <= '0;
                else
                    rd_ptr <= rd_ptr + 1'b1;
            end

            if (write_accepted && !read_accepted)
                count <= count + 1'b1;
            else if (read_accepted && !write_accepted)
                count <= count - 1'b1;
        end
    end
endmodule
