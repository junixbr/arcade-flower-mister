// SPDX-License-Identifier: GPL-2.0-or-later

/* verilator lint_off WIDTH */
/* verilator lint_off UNUSEDSIGNAL */
/* verilator lint_off UNUSEDPARAM */
/* verilator lint_off PINCONNECTEMPTY */
/* verilator lint_off CASEINCOMPLETE */
/* verilator lint_off VARHIDDEN */
`include "cpu/tv80_alu.v"
`include "cpu/tv80_mcode.v"
`include "cpu/tv80_reg.v"
`include "cpu/tv80_core.v"
`include "cpu/tv80s.v"
/* verilator lint_on VARHIDDEN */
/* verilator lint_on CASEINCOMPLETE */
/* verilator lint_on PINCONNECTEMPTY */
/* verilator lint_on UNUSEDPARAM */
/* verilator lint_on UNUSEDSIGNAL */
/* verilator lint_on WIDTH */

module flower_bus (
    input  logic        clk,
    input  logic        reset,
    input  logic        vblank,
    input  logic [7:0]  p1_n,
    input  logic [7:0]  p2_n,
    input  logic        coin1_n,
    input  logic        start1_n,
    input  logic        start2_n,
    input  logic [15:3] dips,

    input  logic        rom_available,
    input  logic [7:0]  rom_data,
    output logic        rom_read,
    output logic [17:0] rom_addr,

    input  logic [12:0] sprite_vram_addr,
    input  logic [10:0] text_vram_addr,
    input  logic [8:0]  fg_vram_addr,
    input  logic [8:0]  bg_vram_addr,
    output logic [7:0]  sprite_vram_data,
    output logic [7:0]  text_vram_data,
    output logic [7:0]  fg_vram_data,
    output logic [7:0]  bg_vram_data,

    output logic        flip_screen,
    output logic        coin_meter,
    output logic [7:0]  fg_scroll,
    output logic [7:0]  bg_scroll,

    output logic        video_wr,
    output logic        command_wr,
    output logic        sound_wr,
    output logic [15:0] trace_addr,
    output logic [7:0]  trace_data,
    output logic [1:0]  trace_cpu
);
    localparam logic [1:0] MAIN = 2'd0, SUB = 2'd1, AUDIO = 2'd2;
    localparam logic [19:0] IRQ_AUDIO_LAST = 20'd819199;

    logic [3:0] phase;
    wire ce_cpu = phase == 4'd15;
    wire [1:0] slot = phase[1:0];

    logic [2:0] req, mem_write, mreq_n, iorq_n, rd_n, wr_n, m1_n;
    logic [2:0] int_n, nmi_n, ready;
    logic [15:0] cpu_addr [0:2];
    logic [7:0] cpu_dout [0:2];
    logic [7:0] cpu_reply [0:2];

    logic vblank_d;
    wire vblank_start = vblank && !vblank_d;
    logic main_irq, sub_irq, audio_irq;
    logic [19:0] audio_timer;
    wire audio_ack = !iorq_n[AUDIO] && !m1_n[AUDIO];
    logic audio_ack_d;
    logic audio_nmi_enabled, audio_nmi_pending, audio_nmi_low;
    logic [4:1] outlatch;
    logic [7:0] sound_command;

    assign int_n = ~{audio_irq, sub_irq, main_irq};
    assign nmi_n = {~audio_nmi_low, 1'b1, coin1_n};
    assign flip_screen = outlatch[1];

    genvar i;
    generate
        for (i = 0; i < 3; i = i + 1) begin : cpus
            assign req[i] = !mreq_n[i] && (!rd_n[i] || !wr_n[i]);
            assign mem_write[i] = !wr_n[i];
            tv80s cpu (
                .clk(clk),
                .reset_n(!reset),
                .cen(ce_cpu),
                .wait_n(!req[i] || ready[i]),
                .int_n(int_n[i]),
                .nmi_n(nmi_n[i]),
                .busrq_n(1'b1),
                .m1_n(m1_n[i]),
                .mreq_n(mreq_n[i]),
                .iorq_n(iorq_n[i]),
                .rd_n(rd_n[i]),
                .wr_n(wr_n[i]),
                /* verilator lint_off PINCONNECTEMPTY */
                .rfsh_n(),
                .halt_n(),
                .busak_n(),
                /* verilator lint_on PINCONNECTEMPTY */
                .A(cpu_addr[i]),
                .dout(cpu_dout[i]),
                .di(!iorq_n[i] ? (!m1_n[i] ? 8'hff : 8'h00) : cpu_reply[i])
            );
        end
    endgenerate

    typedef enum logic [2:0] {PORT, ROM, WORK, TEXT, FG, BG, AUDIO_RAM} target_t;
    target_t target;
    logic [15:0] addr;
    logic [7:0] data_out, port_data;
    logic bus_req, bus_write, bus_ready;

    always_comb begin
        addr = 16'd0;
        data_out = 8'd0;
        bus_req = 1'b0;
        bus_write = 1'b0;
        bus_ready = 1'b0;
        if (slot != 2'd3) begin
            addr = cpu_addr[slot];
            data_out = cpu_dout[slot];
            bus_req = req[slot];
            bus_write = mem_write[slot];
            bus_ready = ready[slot];
        end

        target = PORT;
        port_data = 8'd0;
        if (slot == AUDIO) begin
            if (addr < 16'h4000 && !bus_write)
                target = ROM;
            else if (addr >= 16'hc000 && addr <= 16'hc7ff)
                target = AUDIO_RAM;
            else if (addr == 16'h6000)
                port_data = sound_command;
        end else begin
            if (addr < 16'h8000 && !bus_write)
                target = ROM;
            else if (addr >= 16'hc000 && addr <= 16'hdfff)
                target = WORK;
            else if (addr >= 16'he000 && addr <= 16'hefff)
                target = TEXT;
            else if (addr >= 16'hf000 && addr <= 16'hf1ff)
                target = FG;
            else if (addr >= 16'hf800 && addr <= 16'hf9ff)
                target = BG;
            else begin
                case (addr)
                    16'ha100: port_data = p1_n;
                    16'ha101: port_data = p2_n;
                    16'ha102: port_data = {dips[7:3], start2_n, start1_n, coin1_n};
                    16'ha103: port_data = dips[15:8];
                    16'hf200: port_data = fg_scroll;
                    16'hfa00: port_data = bg_scroll;
                    default: port_data = 8'd0;
                endcase
            end
        end
    end

    wire grant = !reset && bus_req && !bus_ready && (target != ROM || rom_available);
    assign rom_read = grant && target == ROM;

    assign rom_addr = {1'b0, slot == AUDIO, slot == SUB,
                       slot != AUDIO && addr[14], addr[13:0]};

    logic [7:0] work_data, text_data, fg_data, bg_data, audio_data;

    flower_ram #(.ADDR_WIDTH(13), .VIDEO_PORT(1)) work_ram (
        .clk(clk), .wr(grant && bus_write && target == WORK),
        .addr(addr[12:0]), .data_in(data_out), .data_out(work_data),
        .video_addr(sprite_vram_addr), .video_data(sprite_vram_data)
    );
    flower_ram #(.ADDR_WIDTH(12), .VIDEO_PORT(1)) text_ram (
        .clk(clk), .wr(grant && bus_write && target == TEXT),
        .addr(addr[11:0]), .data_in(data_out), .data_out(text_data),
        .video_addr({1'b0, text_vram_addr}), .video_data(text_vram_data)
    );
    flower_ram #(.VIDEO_PORT(1)) fg_ram (
        .clk(clk), .wr(grant && bus_write && target == FG),
        .addr(addr[8:0]), .data_in(data_out), .data_out(fg_data),
        .video_addr(fg_vram_addr), .video_data(fg_vram_data)
    );
    flower_ram #(.VIDEO_PORT(1)) bg_ram (
        .clk(clk), .wr(grant && bus_write && target == BG),
        .addr(addr[8:0]), .data_in(data_out), .data_out(bg_data),
        .video_addr(bg_vram_addr), .video_data(bg_vram_data)
    );
    /* verilator lint_off PINCONNECTEMPTY */
    flower_ram #(.ADDR_WIDTH(11)) audio_ram (
        .clk(clk), .wr(grant && bus_write && target == AUDIO_RAM),
        .addr(addr[10:0]), .data_in(data_out), .data_out(audio_data),
        .video_addr(11'd0), .video_data()
    );
    /* verilator lint_on PINCONNECTEMPTY */

    logic reply_pending;
    logic [1:0] reply_cpu;
    target_t reply_target;
    logic [7:0] reply_port, response;

    always_comb begin
        case (reply_target)
            ROM:       response = rom_data;
            WORK:      response = work_data;
            TEXT:      response = text_data;
            FG:        response = fg_data;
            BG:        response = bg_data;
            AUDIO_RAM: response = audio_data;
            default:   response = reply_port;
        endcase
    end

    always_ff @(posedge clk) begin
        if (reset) begin
            phase <= 4'd0;
            ready <= 3'd0;
            reply_pending <= 1'b0;
            reply_cpu <= MAIN;
            reply_target <= PORT;
            reply_port <= 8'd0;
            cpu_reply[MAIN] <= 8'd0;
            cpu_reply[SUB] <= 8'd0;
            cpu_reply[AUDIO] <= 8'd0;
        end else begin
            phase <= phase + 4'd1;
            ready <= ready & req;
            reply_pending <= grant;
            if (grant) begin
                reply_cpu <= slot;
                reply_target <= bus_write ? PORT : target;
                reply_port <= port_data;
            end
            if (reply_pending) begin
                ready[reply_cpu] <= 1'b1;
                cpu_reply[reply_cpu] <= response;
            end
        end
    end

    wire game_write = grant && bus_write && slot != AUDIO;
    wire audio_write = grant && bus_write && slot == AUDIO;
    wire write_latch = game_write && addr[15:3] == 13'h1400;
    wire send_command = game_write && addr == 16'ha400;
    wire video_access = game_write && (target == TEXT || target == FG || target == BG ||
                                      (target == WORK && addr >= 16'hde08) ||
                                      addr == 16'ha001 || addr == 16'hf200 || addr == 16'hfa00);
    wire chip_access = audio_write && (addr[15:6] == 10'h200 || addr[15:6] == 10'h280);

    always_ff @(posedge clk) begin
        if (reset) begin
            vblank_d <= vblank;
            main_irq <= 1'b0;
            sub_irq <= 1'b0;
            audio_irq <= 1'b0;
            audio_timer <= 20'd0;
            audio_ack_d <= 1'b0;
            audio_nmi_enabled <= 1'b0;
            audio_nmi_pending <= 1'b0;
            audio_nmi_low <= 1'b0;
            outlatch <= 4'd0;
            sound_command <= 8'd0;
            fg_scroll <= 8'd0;
            bg_scroll <= 8'd0;
            coin_meter <= 1'b0;
            video_wr <= 1'b0;
            command_wr <= 1'b0;
            sound_wr <= 1'b0;
            trace_addr <= 16'd0;
            trace_data <= 8'd0;
            trace_cpu <= MAIN;
        end else begin
            vblank_d <= vblank;
            audio_ack_d <= audio_ack;
            coin_meter <= 1'b0;
            video_wr <= video_access;
            command_wr <= send_command;
            sound_wr <= chip_access;
            if (video_access || send_command || chip_access) begin
                trace_addr <= addr;
                trace_data <= data_out;
                trace_cpu <= slot;
            end

            if (write_latch && addr[2:0] >= 3'd1 && addr[2:0] <= 3'd4) begin
                outlatch[addr[2:0]] <= data_out[0];
                if (addr[2:0] == 3'd2 && outlatch[2] && !data_out[0])
                    main_irq <= 1'b0;
                if (addr[2:0] == 3'd3 && outlatch[3] && !data_out[0])
                    sub_irq <= 1'b0;
                if (addr[2:0] == 3'd4 && !outlatch[4] && data_out[0])
                    coin_meter <= 1'b1;
            end
            if (vblank_start) begin
                main_irq <= 1'b1;
                sub_irq <= 1'b1;
            end

            if (game_write && addr == 16'hf200)
                fg_scroll <= data_out;
            if (game_write && addr == 16'hfa00)
                bg_scroll <= data_out;

            if (audio_ack && !audio_ack_d)
                audio_irq <= 1'b0;
            if (audio_timer == IRQ_AUDIO_LAST) begin
                audio_timer <= 20'd0;
                audio_irq <= 1'b1;
            end else
                audio_timer <= audio_timer + 20'd1;

            if (audio_write && addr == 16'h4001)
                audio_nmi_enabled <= data_out[0];

            if (ce_cpu) begin
                audio_nmi_low <= !audio_nmi_low && audio_nmi_pending;
                if (!audio_nmi_low)
                    audio_nmi_pending <= 1'b0;
            end
            if (send_command) begin
                sound_command <= data_out;
                if (audio_nmi_enabled)
                    audio_nmi_pending <= 1'b1;
            end
        end
    end
endmodule
