// SPDX-License-Identifier: GPL-2.0-or-later
module flower_rom_bank #(
    parameter integer DEPTH = 256,
    parameter integer AW = $clog2(DEPTH)
) (
    input  logic          clk,
    input  logic          wr,
    input  logic [AW-1:0] write_addr,
    input  logic [7:0]    write_data,
    input  logic [AW-1:0] read_addr,
    output logic [7:0]    read_data
);
    (* ramstyle = "M10K, no_rw_check" *) logic [7:0] mem [0:DEPTH-1];

    always_ff @(posedge clk) begin
        if (wr)
            mem[write_addr] <= write_data;
        read_data <= mem[read_addr];
    end
endmodule
