// SPDX-License-Identifier: GPL-2.0-or-later
module flower_video (
    input  logic        clk,
    input  logic        reset,
    input  logic [3:0]  phase,
    input  logic [8:0]  raster_x,
    input  logic [8:0]  raster_y,
    input  logic        flip_screen,
    input  logic [7:0]  fg_scroll,
    input  logic [7:0]  bg_scroll,

    output logic [12:0] sprite_vram_addr,
    output logic [10:0] text_vram_addr,
    output logic [8:0]  fg_vram_addr,
    output logic [8:0]  bg_vram_addr,
    input  logic [7:0]  sprite_vram_data,
    input  logic [7:0]  text_vram_data,
    input  logic [7:0]  fg_vram_data,
    input  logic [7:0]  bg_vram_data,

    output logic [12:0] text_rom_addr,
    output logic [13:0] tile_rom_addr,
    output logic [13:0] sprite_rom_addr,
    output logic [7:0]  palette_addr,
    input  logic [7:0]  text_rom_data,
    input  logic [15:0] tile_rom_data,
    input  logic [15:0] sprite_rom_data,
    input  logic [11:0] palette_data,
    output logic [23:0] rgb
);
    logic frame_flip;
    logic [7:0] line_fg_scroll, line_bg_scroll;
    wire start_line = phase == 4'd0 && raster_x == 9'd0;
    wire [8:0] x = frame_flip ? 9'd287 - raster_x : raster_x;
    wire [7:0] y = frame_flip ? 8'd255 - raster_y[7:0] : raster_y[7:0];

    wire [7:2] tile_x = x[7:2] - 6'd4;
    wire [7:0] bg_y = y + line_bg_scroll;
    wire [7:0] fg_y = y + line_fg_scroll;
    wire [5:0] text_col = x[8:3] - 6'd2;

    wire [4:0] text_row = y[7:3];
    wire [9:0] text_index = text_col[5] ? {text_col[4:0], text_row} :
                                                         {text_row, text_col[4:0]};
    wire attr_fetch = phase == 4'd1;

    assign text_vram_addr = {attr_fetch, text_index};
    assign bg_vram_addr = {attr_fetch, bg_y[7:4], tile_x[7:4]};
    assign fg_vram_addr = {attr_fetch, fg_y[7:4], tile_x[7:4]};

    logic [7:0] tx_code, bg_code, fg_code;
    logic [3:0] bg_color, fg_color;
    logic [5:0] tx_color;
    logic [3:0] bg_line, fg_line;
    logic [1:0] bit_x;
    logic [7:0] bg_index, tx_index;
    logic tx_opaque;
    wire [1:0] bit_offset = ~bit_x;
    wire [3:0] text_plane1 = text_rom_data[7:4];
    wire [3:0] text_plane0 = text_rom_data[3:0];
    wire [3:0] tile_plane3 = tile_rom_data[15:12];
    wire [3:0] tile_plane2 = tile_rom_data[11:8];
    wire [3:0] tile_plane1 = tile_rom_data[7:4];
    wire [3:0] tile_plane0 = tile_rom_data[3:0];
    wire [1:0] text_pen = {text_plane1[bit_offset], text_plane0[bit_offset]};
    wire [3:0] tile_pen = {tile_plane3[bit_offset], tile_plane2[bit_offset],
                           tile_plane1[bit_offset], tile_plane0[bit_offset]};

    wire [7:0] sprite_index;
    wire sprite_opaque;
    flower_sprites sprites (
        .clk(clk), .reset(reset), .start_line(start_line),
        .raster_y(raster_y), .sample_x(x), .flip_screen(frame_flip),
        .ram_addr(sprite_vram_addr), .ram_data(sprite_vram_data),
        .gfx_addr(sprite_rom_addr), .gfx_data(sprite_rom_data),
        .opaque(sprite_opaque), .palette_index(sprite_index)
    );

    assign text_rom_addr = {1'b0, tx_code, y[2:0], x[2]};
    assign tile_rom_addr = (phase == 4'd3) ?
                           {fg_code, fg_line[3], tile_x[3], fg_line[2:0], tile_x[2]} :
                           {bg_code, bg_line[3], tile_x[3], bg_line[2:0], tile_x[2]};

    function automatic [7:0] expand_color(input [3:0] nibble);
        expand_color = (nibble[0] ? 8'h0e : 8'h00) + (nibble[1] ? 8'h1f : 8'h00) +
                       (nibble[2] ? 8'h43 : 8'h00) + (nibble[3] ? 8'h8f : 8'h00);
    endfunction

    always_ff @(posedge clk) begin
        if (reset) begin
            frame_flip <= 1'b0;
            line_fg_scroll <= 8'd0;
            line_bg_scroll <= 8'd0;
            tx_code <= 8'd0;
            bg_code <= 8'd0;
            fg_code <= 8'd0;
            bg_color <= 4'd0;
            fg_color <= 4'd0;
            tx_color <= 6'd0;
            bg_line <= 4'd0;
            fg_line <= 4'd0;
            bit_x <= 2'd0;
            bg_index <= 8'd0;
            tx_index <= 8'd0;
            tx_opaque <= 1'b0;
            palette_addr <= 8'd0;
            rgb <= 24'd0;
        end else begin
            if (start_line && raster_y == 9'd0)
                frame_flip <= flip_screen;
            if (phase == 4'd11 && raster_x == 9'd383) begin
                line_fg_scroll <= fg_scroll;
                line_bg_scroll <= bg_scroll;
            end

            case (phase)
                4'd0: begin
                    bg_line <= bg_y[3:0];
                    fg_line <= fg_y[3:0];
                    bit_x <= x[1:0];
                end
                4'd1: begin
                    tx_code <= text_vram_data;
                    bg_code <= bg_vram_data;
                    fg_code <= fg_vram_data;
                end
                4'd2: begin
                    bg_color <= bg_vram_data[7:4];
                    fg_color <= fg_vram_data[7:4];
                    tx_color <= text_vram_data[7:2];
                end
                4'd3: begin
                    bg_index <= {bg_color, tile_pen};
                    tx_index <= {tx_color, text_pen};
                    tx_opaque <= text_pen != 2'b11;
                end
                4'd4: begin
                    if (tx_opaque)
                        palette_addr <= tx_index;
                    else if (sprite_opaque)
                        palette_addr <= sprite_index;
                    else if (tile_pen != 4'hf)
                        palette_addr <= {fg_color, tile_pen};
                    else
                        palette_addr <= bg_index;
                end
                4'd6: rgb <= {expand_color(palette_data[11:8]),
                              expand_color(palette_data[7:4]),
                              expand_color(palette_data[3:0])};
                default: ;
            endcase
        end
    end
endmodule
