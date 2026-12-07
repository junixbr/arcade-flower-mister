// SPDX-License-Identifier: GPL-2.0-or-later
module flower_ram #(
    parameter integer ADDR_WIDTH = 9,
    parameter bit VIDEO_PORT = 0
) (
    input  logic                  clk,
    input  logic                  wr,
    input  logic [ADDR_WIDTH-1:0] addr,
    input  logic [7:0]            data_in,
    output logic [7:0]            data_out,

    /* verilator lint_off UNUSEDSIGNAL */
    input  logic [ADDR_WIDTH-1:0] video_addr,
    /* verilator lint_on UNUSEDSIGNAL */
    output logic [7:0]            video_data
);

    (* ramstyle = "M10K, no_rw_check" *) logic [7:0] mem [0:(1 << ADDR_WIDTH)-1];

    always_ff @(posedge clk) begin
        if (wr)
            mem[addr] <= data_in;
        data_out <= mem[addr];
    end

    generate
        if (VIDEO_PORT) begin : video_port
            logic [7:0] video_raw, forwarded_data;
            logic same_address;

            always_ff @(posedge clk) begin
                video_raw <= mem[video_addr];
                same_address <= wr && addr == video_addr;
                forwarded_data <= data_in;
            end

            assign video_data = same_address ? forwarded_data : video_raw;
        end else begin : no_video_port
            assign video_data = 8'd0;
        end
    endgenerate
endmodule
