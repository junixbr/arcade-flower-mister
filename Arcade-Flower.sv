// SPDX-License-Identifier: GPL-2.0-or-later
module emu (
    `include "sys/emu_ports.vh"
);

    assign ADC_BUS = 'z;
    assign USER_OUT = '1;
    assign {UART_RTS, UART_TXD, UART_DTR} = '0;
    assign {SD_SCK, SD_MOSI, SD_CS} = 'z;
    assign {SDRAM_DQ, SDRAM_A, SDRAM_BA, SDRAM_CLK, SDRAM_CKE, SDRAM_DQML,
            SDRAM_DQMH, SDRAM_nWE, SDRAM_nCAS, SDRAM_nRAS, SDRAM_nCS} = 'z;
    assign {DDRAM_CLK, DDRAM_BURSTCNT, DDRAM_ADDR, DDRAM_DIN, DDRAM_BE,
            DDRAM_RD, DDRAM_WE} = '0;
    assign {VGA_F1, VGA_SCALER, VGA_DISABLE, HDMI_FREEZE,
            HDMI_BLACKOUT, HDMI_BOB_DEINT} = '0;
    wire signed [15:0] pcm;
    assign AUDIO_S = 1'b1;
    assign AUDIO_L = pcm;
    assign AUDIO_R = pcm;
    assign AUDIO_MIX = 2'b00;
    assign {LED_DISK, LED_POWER, BUTTONS} = '0;
    assign VIDEO_ARX = 13'd4;
    assign VIDEO_ARY = 13'd3;

    `ifdef MISTER_FB
    assign {FB_EN, FB_FORMAT, FB_WIDTH, FB_HEIGHT, FB_BASE, FB_STRIDE,
            FB_FORCE_BLANK} = '0;
    `ifdef MISTER_FB_PALETTE
    assign {FB_PAL_CLK, FB_PAL_ADDR, FB_PAL_DOUT} = '0;
    `endif
    `endif

    `ifdef MISTER_DUAL_SDRAM
    assign {SDRAM2_DQ, SDRAM2_A, SDRAM2_BA, SDRAM2_CLK, SDRAM2_CKE,
            SDRAM2_nWE, SDRAM2_nCAS, SDRAM2_nRAS, SDRAM2_nCS} = 'z;
    `endif

    `include "build_id.v"
    localparam CONF_STR = {"Flower;;", "J1,Laser,Missile,Cutter,Coin,Start 1,Start 2;", "R[0],Reset;", "V,v", `BUILD_DATE};

    wire clk_arcade, pll_locked;
    pll pll (
        .refclk(CLK_50M),
        .outclk_0(clk_arcade),
        .locked(pll_locked)
    );

    logic lock_meta = 1'b0;
    logic lock_sync = 1'b0;
    logic reset_meta = 1'b1;
    logic reset_sync = 1'b1;
    always_ff @(posedge clk_arcade) begin
        lock_meta <= pll_locked;
        lock_sync <= lock_meta;
        reset_meta <= RESET;
        reset_sync <= reset_meta;
    end

    wire [31:0] joystick_0, joystick_1;
    wire [2:0] cabinet = joystick_0[9:7] | joystick_1[9:7];
    wire forced_scandoubler;
    wire [1:0] buttons;
    wire [127:0] status;
    wire [21:0] gamma_bus;
    wire ioctl_download, ioctl_wr;
    wire [15:0] ioctl_index;
    wire [26:0] ioctl_addr;
    wire [7:0] ioctl_dout;
    wire [31:0] no_sd_lba [1];
    wire [5:0] no_sd_block_count [1];
    wire [7:0] no_sd_data [1];

    assign no_sd_lba[0] = 32'd0;
    assign no_sd_block_count[0] = 6'd0;
    assign no_sd_data[0] = 8'd0;

    hps_io #(.CONF_STR(CONF_STR), .WIDE(0)) hps (
        .clk_sys(clk_arcade),
        .HPS_BUS(HPS_BUS),
        .EXT_BUS(),
        .gamma_bus(gamma_bus),
        .forced_scandoubler(forced_scandoubler),
        .buttons(buttons),
        .status(status),
        .status_menumask(16'd0),
        .status_in(128'd0),
        .status_set(1'b0),
        .video_rotated(1'b0),
        .new_vmode(1'b0),
        .info_req(1'b0),
        .info(8'd0),
        .sd_lba(no_sd_lba),
        .sd_blk_cnt(no_sd_block_count),
        .sd_rd(1'b0),
        .sd_wr(1'b0),
        .sd_buff_din(no_sd_data),
        .joystick_0(joystick_0),
        .joystick_1(joystick_1),
        .joystick_0_rumble(16'd0),
        .joystick_1_rumble(16'd0),
        .joystick_2_rumble(16'd0),
        .joystick_3_rumble(16'd0),
        .joystick_4_rumble(16'd0),
        .joystick_5_rumble(16'd0),
        .joystick_0_ffb(56'd0),
        .joystick_1_ffb(56'd0),
        .joystick_2_ffb(56'd0),
        .joystick_3_ffb(56'd0),
        .joystick_4_ffb(56'd0),
        .joystick_5_ffb(56'd0),
        .ps2_kbd_clk_in(1'b1),
        .ps2_kbd_data_in(1'b1),
        .ps2_kbd_led_status(3'd0),
        .ps2_kbd_led_use(3'd0),
        .ps2_mouse_clk_in(1'b1),
        .ps2_mouse_data_in(1'b1),
        .ioctl_download(ioctl_download),
        .ioctl_wr(ioctl_wr),
        .ioctl_index(ioctl_index),
        .ioctl_addr(ioctl_addr),
        .ioctl_dout(ioctl_dout),
        .ioctl_wait(1'b0),
        .ioctl_upload_req(1'b0),
        .ioctl_upload_index(8'd0),
        .ioctl_din(8'd0)
    );

    wire ce_pix, hsync, vsync, hblank, vblank;
    wire rom_valid, load_busy, load_error, arcade_reset;
    wire video_wr, command_wr, sound_wr;
    logic [22:0] bus_activity;
    wire [23:0] rgb;
    assign LED_USER = load_busy || load_error || (rom_valid && arcade_reset) ||
                      bus_activity != 23'd0;

    always_ff @(posedge clk_arcade) begin
        if (arcade_reset)
            bus_activity <= 23'd0;
        else if (video_wr || command_wr || sound_wr)
            bus_activity <= 23'h7fffff;
        else if (bus_activity != 23'd0)
            bus_activity <= bus_activity - 23'd1;
    end

    flower_top core (
        .clk(clk_arcade),
        .reset(!lock_sync),
        .run_reset(reset_sync || buttons[1] || status[0]),
        .p1_n({1'b1, ~joystick_0[6:4], ~joystick_0[0], ~joystick_0[1], ~joystick_0[2], ~joystick_0[3]}),
        .p2_n({1'b1, ~joystick_1[6:4], ~joystick_1[0], ~joystick_1[1], ~joystick_1[2], ~joystick_1[3]}),
        .coin1_n(~cabinet[0]),
        .start1_n(~cabinet[1]),
        .start2_n(~cabinet[2]),
        .ioctl_download(ioctl_download),
        .ioctl_wr(ioctl_wr),
        .ioctl_index(ioctl_index),
        .ioctl_addr(ioctl_addr),
        .ioctl_dout(ioctl_dout),
        .rom_valid(rom_valid),
        .load_busy(load_busy),
        .load_error(load_error),
        .arcade_reset(arcade_reset),
        .dips(),
        .rom_read(1'b0),
        .rom_addr(18'd0),
        .rom_data(),
        .flip_screen(),
        .coin_meter(),
        .fg_scroll(),
        .bg_scroll(),
        .video_wr(video_wr),
        .command_wr(command_wr),
        .sound_wr(sound_wr),
        .trace_addr(),
        .trace_data(),
        .trace_cpu(),
        .ce_pix(ce_pix),
        .hcnt(),
        .vcnt(),
        .hsync(hsync),
        .vsync(vsync),
        .hblank(hblank),
        .vblank(vblank),
        .pcm(pcm),
        .pcm_valid(),
        .rgb(rgb)
    );

    arcade_video #(.WIDTH(288), .DW(24)) video (
        .clk_video(clk_arcade),
        .ce_pix(ce_pix),
        .RGB_in(rgb),
        .HBlank(hblank),
        .VBlank(vblank),
        .HSync(hsync),
        .VSync(vsync),
        .CLK_VIDEO(CLK_VIDEO),
        .CE_PIXEL(CE_PIXEL),
        .VGA_R(VGA_R),
        .VGA_G(VGA_G),
        .VGA_B(VGA_B),
        .VGA_HS(VGA_HS),
        .VGA_VS(VGA_VS),
        .VGA_DE(VGA_DE),
        .VGA_SL(VGA_SL),
        .fx(3'd0),
        .forced_scandoubler(forced_scandoubler),
        .gamma_bus(gamma_bus)
    );

endmodule
