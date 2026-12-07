// SPDX-License-Identifier: GPL-2.0-or-later
module flower_sprites (
    input  logic        clk,
    input  logic        reset,
    input  logic        start_line,
    input  logic [8:0]  raster_y,
    input  logic [8:0]  sample_x,
    input  logic        flip_screen,

    output logic [12:0] ram_addr,
    input  logic [7:0]  ram_data,
    output logic [13:0] gfx_addr,
    input  logic [15:0] gfx_data,
    output logic        opaque,
    output logic [7:0]  palette_index
);
    typedef enum logic [2:0] {IDLE, CLEAR_LINE, FETCH, SETUP_TILE, DRAW, NEXT_SPRITE} state_t;
    state_t state;
    logic [5:0] record_index;
    logic [2:0] fetch_index;
    logic [7:0] y_raw;
    logic flip_y, flip_x;
    logic [5:0] code_low;
    logic [1:0] code_high;
    logic [7:0] scale;
    logic [15:0] x_raw;
    logic [3:0] color;
    logic [8:0] prepare_y, clear_x;
    logic       draw_bank;
    logic [1:0] line_valid;

    wire [7:0] base_code = {code_high, code_low};
    wire double_y = scale[7];
    wire double_x = scale[3];
    wire [2:0] zoom_y = scale[6:4];
    wire [2:0] zoom_x = scale[2:0];
    wire [4:0] px = {1'b0, zoom_x, 1'b0} + 5'd2;
    wire [4:0] py = {1'b0, zoom_y, 1'b0} + 5'd2;
    wire [4:0] gap_x = 5'd16 - px;
    wire [4:0] gap_y = 5'd16 - py;

    function automatic [3:0] zoom_sample(input [2:0] zoom, input [3:0] position);
        logic [63:0] samples;
        begin

            case (zoom)
                3'd0: samples = 64'h0000000000000080;
                3'd1: samples = 64'h000000000000c840;
                3'd2: samples = 64'h0000000000da7520;
                3'd3: samples = 64'h00000000eca86420;
                3'd4: samples = 64'h000000ecb9764310;
                3'd5: samples = 64'h0000edba97653210;
                3'd6: samples = 64'h00edcba976543210;
                default: samples = 64'hfedcba9876543210;
            endcase
            zoom_sample = samples[{position, 2'b00} +: 4];
        end
    endfunction

    wire signed [17:0] base_x = $signed({2'd0, x_raw}) - 18'sd39;
    wire signed [17:0] sprite_x = flip_screen ?
        18'sd288 - base_x - (double_x ? 18'sd32 : 18'sd16) : base_x;
    wire signed [17:0] first_x = sprite_x +
        $signed({13'd0, double_x ? gap_x : gap_x >> 1});
    wire signed [17:0] first_y = 18'sd241 - $signed({10'd0, y_raw}) -
        (flip_screen ? 18'sd2 : 18'sd0) - (double_y ? 18'sd16 : 18'sd0) +
        $signed({13'd0, double_y ? gap_y : gap_y >> 1});
    wire signed [17:0] delta_y = $signed({9'd0, prepare_y}) - first_y;
    wire [5:0] width_x = double_x ? {px, 1'b0} : {1'b0, px};
    wire [5:0] height_y = double_y ? {py, 1'b0} : {1'b0, py};
    wire valid_y = delta_y >= 18'sd0 && delta_y < $signed({12'd0, height_y});
    wire second_y = delta_y[4:0] >= py;
    wire [4:0] local_y = second_y ? delta_y[4:0] - py : delta_y[4:0];
    wire [3:0] src_y_pos = 4'(flip_y ? py - 5'd1 - local_y : local_y);

    logic [7:0] row_code;
    logic [3:0] row_y;
    logic [4:0] draw_x;
    logic signed [17:0] row_x;
    wire second_x = draw_x >= px;
    wire [4:0] local_x = second_x ? draw_x - px : draw_x;
    wire [3:0] src_x_pos = 4'(flip_x ? px - 5'd1 - local_x : local_x);
    wire [3:0] src_x = zoom_sample(zoom_x, src_x_pos);
    wire [7:0] code = row_code + ((second_x ^ (flip_x && double_x)) ? 8'd8 : 8'd0);
    wire signed [17:0] dest_x = row_x + $signed({13'd0, draw_x});

    assign ram_addr = 13'h1e00 + {4'd0, record_index, fetch_index};
    assign gfx_addr = {code, row_y[3], src_x[3], row_y[2:0], src_x[2]};

    logic pixel_pending;
    logic [1:0] pixel_bit;
    logic [8:0] pending_x;
    wire [1:0] bit_offset = ~pixel_bit;
    wire [3:0] plane3 = gfx_data[15:12];
    wire [3:0] plane2 = gfx_data[11:8];
    wire [3:0] plane1 = gfx_data[7:4];
    wire [3:0] plane0 = gfx_data[3:0];
    wire [3:0] pen = {plane3[bit_offset], plane2[bit_offset],
                      plane1[bit_offset], plane0[bit_offset]};

    (* ramstyle = "M10K, no_rw_check" *) logic [8:0] line_buffer [0:1023];
    logic [8:0] line_pixel;
    wire clearing = state == CLEAR_LINE;
    wire line_write = !reset && (clearing || (pixel_pending && pen != 4'hf));
    wire [9:0] line_write_addr = {draw_bank, clearing ? clear_x : pending_x};
    wire [8:0] line_write_data = clearing ? 9'd0 : {1'b1, color, pen};

    always_ff @(posedge clk) begin
        if (line_write)
            line_buffer[line_write_addr] <= line_write_data;
        line_pixel <= line_buffer[{raster_y[0], sample_x}];
    end

    assign opaque = line_valid[raster_y[0]] && line_pixel[8];
    assign palette_index = line_pixel[7:0];

    wire [8:0] next_y = (raster_y == 9'd263) ? 9'd0 : raster_y + 9'd1;

    always_ff @(posedge clk) begin
        if (reset) begin
            state <= IDLE;
            line_valid <= 2'b00;
            pixel_pending <= 1'b0;
            record_index <= 6'd63;
            fetch_index <= 3'd0;
            y_raw <= 8'd0;
            flip_y <= 1'b0;
            flip_x <= 1'b0;
            code_low <= 6'd0;
            code_high <= 2'd0;
            scale <= 8'd0;
            x_raw <= 16'd0;
            color <= 4'd0;
            prepare_y <= 9'd0;
            clear_x <= 9'd0;
            draw_bank <= 1'b0;
            row_code <= 8'd0;
            row_y <= 4'd0;
            row_x <= 18'sd0;
            draw_x <= 5'd0;
            pixel_bit <= 2'd0;
            pending_x <= 9'd0;
        end else begin
            pixel_pending <= 1'b0;
            if (start_line) begin
                state <= IDLE;
                draw_bank <= next_y[0];
                line_valid[next_y[0]] <= 1'b0;
                if (next_y >= 9'd16 && next_y < 9'd240) begin
                    prepare_y <= flip_screen ? 9'd255 - next_y : next_y;
                    clear_x <= 9'd0;
                    record_index <= 6'd63;
                    fetch_index <= 3'd0;
                    state <= CLEAR_LINE;
                end
            end else begin
                case (state)
                    CLEAR_LINE: begin
                        if (clear_x == 9'd287)
                            state <= FETCH;
                        else
                            clear_x <= clear_x + 9'd1;
                    end
                    FETCH: begin
                        case (fetch_index)
                            3'd1: y_raw <= ram_data;
                            3'd2: {flip_y, flip_x, code_low} <= ram_data;
                            3'd3: code_high <= {ram_data[3], ram_data[0]};
                            3'd4: scale <= ram_data;
                            3'd5: x_raw[7:0] <= ram_data;
                            3'd6: x_raw[15:8] <= ram_data;
                            3'd7: color <= ram_data[7:4];
                            default: ;
                        endcase
                        fetch_index <= fetch_index + 3'd1;
                        if (fetch_index == 3'd7)
                            state <= SETUP_TILE;
                    end
                    SETUP_TILE: begin
                        state <= NEXT_SPRITE;
                        if (valid_y && first_x < 18'sd288 &&
                            first_x + $signed({12'd0, width_x}) > 18'sd0) begin
                            row_code <= base_code + {7'd0, second_y ^ (flip_y && double_y)};
                            row_y <= zoom_sample(zoom_y, src_y_pos);
                            row_x <= first_x;
                            draw_x <= 5'd0;
                            state <= DRAW;
                        end
                    end
                    DRAW: begin
                        pixel_pending <= dest_x >= 18'sd0 && dest_x < 18'sd288;
                        pending_x <= dest_x[8:0];
                        pixel_bit <= src_x[1:0];
                        draw_x <= draw_x + 5'd1;
                        if ({1'b0, draw_x} + 6'd1 == width_x)
                            state <= NEXT_SPRITE;
                    end
                    NEXT_SPRITE: begin
                        if (record_index == 6'd1) begin
                            line_valid[draw_bank] <= 1'b1;
                            state <= IDLE;
                        end else begin
                            record_index <= record_index - 6'd1;
                            state <= FETCH;
                        end
                    end
                    default: state <= IDLE;
                endcase
            end
        end
    end
endmodule
