// SPDX-License-Identifier: GPL-2.0-or-later
module flower_top (
    input  logic        clk,
    input  logic        reset,
    input  logic        run_reset,
    input  logic [7:0]  p1_n,
    input  logic [7:0]  p2_n,
    input  logic        coin1_n,
    input  logic        start1_n,
    input  logic        start2_n,

    input  logic        ioctl_download,
    input  logic        ioctl_wr,
    input  logic [15:0] ioctl_index,
    input  logic [26:0] ioctl_addr,
    input  logic [7:0]  ioctl_dout,

    output logic        rom_valid,
    output logic        load_busy,
    output logic        load_error,
    output logic        arcade_reset,
    (* noprune *) output logic [15:0] dips,

    input  logic        rom_read,
    input  logic [17:0] rom_addr,
    output logic [7:0]  rom_data,

    output logic        flip_screen,
    output logic        coin_meter,
    output logic [7:0]  fg_scroll,
    output logic [7:0]  bg_scroll,
    output logic        video_wr,
    output logic        command_wr,
    output logic        sound_wr,
    output logic [15:0] trace_addr,
    output logic [7:0]  trace_data,
    output logic [1:0]  trace_cpu,

    output logic        ce_pix,
    output logic [8:0]  hcnt,
    output logic [8:0]  vcnt,
    output logic        hsync,
    output logic        vsync,
    output logic        hblank,
    output logic        vblank,
    output logic signed [15:0] pcm,
    output logic        pcm_valid,
    output logic [23:0] rgb
);

    localparam logic [17:0] ROM_BYTES = 18'h32820;
    localparam logic [17:0] GRAPHICS_START = 18'h14000;
    localparam logic [17:0] GRAPHICS_END = 18'h26000;
    localparam logic [15:0] ROM_INDEX = 16'd0;
    localparam logic [15:0] DIP_INDEX = 16'd254;
    localparam logic [17:0] DIP_BYTES = 18'd8;

    logic [3:0] pixel_div;
    logic [2:0] color;
    logic [23:0] scene_rgb;

    assign ce_pix = !reset && pixel_div == 4'd11;
    assign hblank = hcnt >= 9'd288;
    assign vblank = vcnt < 9'd16 || vcnt >= 9'd240;
    assign hsync = !(hcnt >= 9'd304 && hcnt < 9'd336);
    assign vsync = !(vcnt >= 9'd248 && vcnt < 9'd252);
    assign rgb = (hblank || vblank) ? 24'h0 : !arcade_reset ? scene_rgb :
                 {{8{color[2]}}, {8{color[1]}}, {8{color[0]}}};

    always_comb begin
        if      (hcnt < 9'd36)  color = 3'b111;
        else if (hcnt < 9'd72)  color = 3'b110;
        else if (hcnt < 9'd108) color = 3'b011;
        else if (hcnt < 9'd144) color = 3'b010;
        else if (hcnt < 9'd180) color = 3'b101;
        else if (hcnt < 9'd216) color = 3'b100;
        else if (hcnt < 9'd252) color = 3'b001;
        else                   color = 3'b000;
    end

    always_ff @(posedge clk) begin
        if (reset) begin
            pixel_div <= 4'd0;
            hcnt <= 9'd0;
            vcnt <= 9'd0;
        end else if (ce_pix) begin
            pixel_div <= 4'd0;
            if (hcnt == 9'd383) begin
                hcnt <= 9'd0;
                vcnt <= (vcnt == 9'd263) ? 9'd0 : vcnt + 9'd1;
            end else begin
                hcnt <= hcnt + 9'd1;
            end
        end else begin
            pixel_div <= pixel_div + 4'd1;
        end
    end

    logic        download_d;
    logic [15:0] transfer_index;
    logic [17:0] transfer_count;
    logic        transfer_error;
    logic [15:0] dip_staging;
    logic        dips_valid;

    wire transfer_start = ioctl_download && !download_d;
    wire transfer_end = !ioctl_download && download_d;
    wire [15:0] current_index = transfer_start ? ioctl_index : transfer_index;
    wire [17:0] current_count = transfer_start ? 18'd0 : transfer_count;
    wire downloading_rom = ioctl_download && current_index == ROM_INDEX;
    wire downloading_dips = ioctl_download && current_index == DIP_INDEX;
    wire rom_start = transfer_start && downloading_rom;
    wire [17:0] write_addr = ioctl_addr[17:0];
    wire [17:0] transfer_limit = downloading_rom ? ROM_BYTES : DIP_BYTES;
    wire byte_expected = ioctl_index == current_index &&
                         ioctl_addr == {9'd0, current_count} &&
                         current_count < transfer_limit;
    wire byte_accepted = byte_expected && (transfer_start || !transfer_error);
    wire [7:0] write_data = (write_addr >= GRAPHICS_START && write_addr < GRAPHICS_END) ?
                            ~ioctl_dout : ioctl_dout;

    logic [7:0] read_data;
    logic [17:0] verify_addr;
    logic verify_active, verify_pending, verify_last;
    logic [15:0] write_crc, read_crc;

    function automatic [15:0] crc16_byte(input [15:0] crc, input [7:0] data);
        reg [15:0] next_crc;
        integer bit_index;
        begin
            next_crc = crc ^ {data, 8'h00};
            for (bit_index = 0; bit_index < 8; bit_index = bit_index + 1)
                next_crc = (next_crc << 1) ^ (next_crc[15] ? 16'h1021 : 16'h0000);
            crc16_byte = next_crc;
        end
    endfunction

    wire verify_read = verify_active && !rom_start;
    wire user_read = rom_read && rom_valid && !rom_start && rom_addr < ROM_BYTES;
    wire cpu_rom_available = rom_valid && !rom_start && !user_read;
    wire cpu_rom_read;
    wire [17:0] cpu_rom_addr;
    wire [17:0] read_addr = verify_read ? verify_addr : user_read ? rom_addr : cpu_rom_addr;
    wire [15:0] next_read_crc = crc16_byte(read_crc, read_data);

    wire [12:0] text_rom_addr, sprite_vram_addr;
    wire [13:0] tile_rom_addr, sprite_rom_addr;
    wire [10:0] text_vram_addr;
    wire [8:0] fg_vram_addr, bg_vram_addr;
    wire [7:0] palette_addr, text_rom_data;
    wire [7:0] sprite_vram_data, text_vram_data, fg_vram_data, bg_vram_data;
    wire [15:0] tile_rom_data, sprite_rom_data;
    wire [11:0] palette_data;

    wire [14:0] sample_addr;
    wire [13:0] volume_addr;
    wire [7:0] sample_data, volume_data;

    flower_roms roms (
        .clk(clk),
        .wr(!reset && downloading_rom && ioctl_wr && byte_accepted),
        .write_addr(write_addr), .write_data(write_data),
        .rd(verify_read || user_read || cpu_rom_read),
        .read_addr(read_addr), .read_data(read_data),
        .text_addr(text_rom_addr), .text_data(text_rom_data),
        .tile_addr(tile_rom_addr), .tile_data(tile_rom_data),
        .sprite_addr(sprite_rom_addr), .sprite_data(sprite_rom_data),
        .palette_addr(palette_addr), .palette_data(palette_data),
        .sample_addr(sample_addr), .sample_data(sample_data),
        .volume_addr(volume_addr), .volume_data(volume_data)
    );

    flower_audio audio (
        .clk(clk), .reset(arcade_reset), .wr(sound_wr),
        .reg_addr({trace_addr[13], trace_addr[5:0]}), .reg_data(trace_data),
        .sample_addr(sample_addr), .sample_data(sample_data),
        .volume_addr(volume_addr), .volume_data(volume_data),
        .pcm(pcm), .pcm_valid(pcm_valid)
    );

    flower_video video (
        .clk(clk), .reset(arcade_reset), .phase(pixel_div),
        .raster_x(hcnt), .raster_y(vcnt), .flip_screen(flip_screen),
        .fg_scroll(fg_scroll), .bg_scroll(bg_scroll),
        .sprite_vram_addr(sprite_vram_addr), .sprite_vram_data(sprite_vram_data),
        .text_vram_addr(text_vram_addr), .text_vram_data(text_vram_data),
        .fg_vram_addr(fg_vram_addr), .fg_vram_data(fg_vram_data),
        .bg_vram_addr(bg_vram_addr), .bg_vram_data(bg_vram_data),
        .text_rom_addr(text_rom_addr), .text_rom_data(text_rom_data),
        .tile_rom_addr(tile_rom_addr), .tile_rom_data(tile_rom_data),
        .sprite_rom_addr(sprite_rom_addr), .sprite_rom_data(sprite_rom_data),
        .palette_addr(palette_addr), .palette_data(palette_data),
        .rgb(scene_rgb)
    );

    assign rom_data = read_data;
    assign load_busy = downloading_rom || verify_active || verify_pending;
    assign arcade_reset = reset || run_reset || downloading_rom || !rom_valid || !dips_valid;

    flower_bus buses (
        .clk(clk),
        .reset(arcade_reset),
        .vblank(vblank),
        .p1_n(p1_n),
        .p2_n(p2_n),
        .coin1_n(coin1_n),
        .start1_n(start1_n),
        .start2_n(start2_n),
        .dips(dips[15:3]),
        .rom_available(cpu_rom_available),
        .rom_data(read_data),
        .rom_read(cpu_rom_read),
        .rom_addr(cpu_rom_addr),
        .sprite_vram_addr(sprite_vram_addr),
        .text_vram_addr(text_vram_addr),
        .fg_vram_addr(fg_vram_addr),
        .bg_vram_addr(bg_vram_addr),
        .sprite_vram_data(sprite_vram_data),
        .text_vram_data(text_vram_data),
        .fg_vram_data(fg_vram_data),
        .bg_vram_data(bg_vram_data),
        .flip_screen(flip_screen),
        .coin_meter(coin_meter),
        .fg_scroll(fg_scroll),
        .bg_scroll(bg_scroll),
        .video_wr(video_wr),
        .command_wr(command_wr),
        .sound_wr(sound_wr),
        .trace_addr(trace_addr),
        .trace_data(trace_data),
        .trace_cpu(trace_cpu)
    );

    always_ff @(posedge clk) begin
        if (reset) begin
            download_d <= 1'b0;
            transfer_index <= 16'hffff;
            transfer_count <= 18'd0;
            transfer_error <= 1'b0;
            dip_staging <= 16'h9dff;
            dips <= 16'h9dff;
            dips_valid <= 1'b0;
            rom_valid <= 1'b0;
            load_error <= 1'b0;
            write_crc <= 16'hffff;
            read_crc <= 16'hffff;
            verify_addr <= 18'd0;
            verify_active <= 1'b0;
            verify_pending <= 1'b0;
            verify_last <= 1'b0;
        end else begin
            download_d <= ioctl_download;
            if (transfer_start) begin
                transfer_index <= ioctl_index;
                transfer_count <= 18'd0;
                transfer_error <= 1'b0;
            end

            if (rom_start) begin
                dips_valid <= 1'b0;
                rom_valid <= 1'b0;
                load_error <= 1'b0;
                write_crc <= 16'hffff;
                verify_active <= 1'b0;
                verify_pending <= 1'b0;
            end else begin
                verify_pending <= verify_read;
                if (verify_read) begin
                    verify_last <= verify_addr == ROM_BYTES - 18'd1;
                    verify_addr <= verify_addr + 18'd1;
                    if (verify_addr == ROM_BYTES - 18'd1)
                        verify_active <= 1'b0;
                end
                if (verify_pending) begin
                    read_crc <= next_read_crc;
                    if (verify_last) begin
                        rom_valid <= next_read_crc == write_crc;
                        load_error <= next_read_crc != write_crc;
                    end
                end
            end

            if (ioctl_wr && (downloading_rom || downloading_dips)) begin
                if (byte_accepted) begin
                    transfer_count <= current_count + 18'd1;
                    if (downloading_rom)
                        write_crc <= crc16_byte(rom_start ? 16'hffff : write_crc, write_data);
                    else if (current_count == 18'd0)
                        dip_staging[7:0] <= ioctl_dout;
                    else if (current_count == 18'd1)
                        dip_staging[15:8] <= ioctl_dout;
                end else begin
                    transfer_error <= 1'b1;
                end
            end

            if (transfer_end && transfer_index == ROM_INDEX) begin
                if (!transfer_error && transfer_count == ROM_BYTES) begin
                    verify_addr <= 18'd0;
                    read_crc <= 16'hffff;
                    verify_active <= 1'b1;
                end else begin
                    load_error <= 1'b1;
                end
            end

            if (transfer_end && transfer_index == DIP_INDEX) begin
                if (!transfer_error && transfer_count == DIP_BYTES) begin
                    dips <= dip_staging;
                    dips_valid <= 1'b1;
                end
            end
        end
    end
endmodule
