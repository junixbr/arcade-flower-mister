// SPDX-License-Identifier: GPL-2.0-or-later
module flower_audio (
    input  logic        clk,
    input  logic        reset,
    input  logic        wr,
    input  logic [6:0]  reg_addr,
    input  logic [7:0]  reg_data,
    output logic [14:0] sample_addr,
    input  logic [7:0]  sample_data,
    output logic [13:0] volume_addr,
    input  logic [7:0]  volume_data,
    output logic signed [15:0] pcm,
    output logic        pcm_valid
);

    localparam logic [10:0] SAMPLE_LAST = 11'd1535;
    logic [10:0] divider;
    wire sample_tick = divider == SAMPLE_LAST;
    wire [2:0] write_voice = reg_addr[5:3];
    wire trigger_write = wr && reg_addr[6] && reg_addr[2:0] == 3'd7;

    logic [15:0] frequency [0:7];
    logic [21:0] start_regs [0:7], start_active [0:7], position [0:7];
    logic [3:0] volume [0:7];
    logic [1:0] bank [0:7];
    logic [7:0] enabled, repeating, retriggered;

    logic [15:0] mix_frequency [0:7];
    logic [21:0] mix_start [0:7], mix_position [0:7];
    logic [3:0] mix_volume [0:7];
    logic [1:0] mix_bank [0:7];
    logic [7:0] mix_enabled, mix_repeat;

    typedef enum logic [2:0] {IDLE, SAMPLE_REQUEST, VOLUME_REQUEST, SUM, OUTPUT_PCM} stage_t;
    stage_t stage;
    logic [2:0] voice;
    logic valid_contribution, stop_voice;
    logic signed [10:0] sum;
    wire [14:0] linear_addr = 15'((mix_start[voice] + mix_position[voice]) >> 7);
    wire cutoff = mix_repeat[voice] ? !mix_bank[voice][0] : sample_data == 8'hff;
    wire current_voice = !retriggered[voice] && !(trigger_write && write_voice == voice);
    wire signed [17:0] extended_sum = {{7{sum[10]}}, sum};
    wire signed [17:0] scaled_sum = (extended_sum <<< 6) + (extended_sum <<< 5);

    assign sample_addr = mix_repeat[voice] ? {mix_start[voice][21:16], mix_position[voice][15:7]}
                                          : linear_addr;
    assign volume_addr = {mix_bank[voice][1], mix_position[voice][6], mix_volume[voice], sample_data};

    always_ff @(posedge clk) begin
        if (reset) begin
            divider <= 11'd0;
            stage <= IDLE;
            voice <= 3'd0;
            pcm <= 16'sd0;
            pcm_valid <= 1'b0;
            sum <= 11'sd0;
            valid_contribution <= 1'b0;
            stop_voice <= 1'b0;
            enabled <= 8'd0;
            repeating <= 8'd0;
            retriggered <= 8'd0;
            for (integer i = 0; i < 8; i++) begin
                frequency[i] <= 16'd0;
                start_regs[i] <= 22'd0;
                start_active[i] <= 22'd0;
                position[i] <= 22'd0;
                volume[i] <= 4'd0;
                bank[i] <= 2'd0;
            end
        end else begin
            divider <= sample_tick ? 11'd0 : divider + 11'd1;
            pcm_valid <= 1'b0;
            case (stage)
                IDLE: if (sample_tick) begin
                    mix_enabled <= enabled;
                    mix_repeat <= repeating;
                    for (integer i = 0; i < 8; i++) begin
                        mix_frequency[i] <= frequency[i];
                        mix_start[i] <= start_active[i];
                        mix_position[i] <= position[i];
                        mix_volume[i] <= volume[i];
                        mix_bank[i] <= bank[i];
                    end
                    retriggered <= 8'd0;
                    voice <= 3'd0;
                    sum <= 11'sd0;
                    stage <= SAMPLE_REQUEST;
                end
                SAMPLE_REQUEST: stage <= VOLUME_REQUEST;
                VOLUME_REQUEST: begin
                    valid_contribution <= mix_enabled[voice] && !cutoff;
                    stop_voice <= mix_enabled[voice] && cutoff;
                    stage <= SUM;
                end
                SUM: begin
                    if (valid_contribution)
                        sum <= sum + $signed({3'd0, volume_data}) - 11'sd128;
                    if (current_voice && valid_contribution)
                        position[voice] <= mix_position[voice] + {6'd0, mix_frequency[voice]};
                    if (current_voice && stop_voice)
                        enabled[voice] <= 1'b0;
                    voice <= voice + 3'd1;
                    stage <= voice == 3'd7 ? OUTPUT_PCM : SAMPLE_REQUEST;
                end
                OUTPUT_PCM: begin
                    if (scaled_sum > 18'sd32767)
                        pcm <= 16'sh7fff;
                    else if (scaled_sum < -18'sd32768)
                        pcm <= 16'sh8000;
                    else
                        pcm <= scaled_sum[15:0];
                    pcm_valid <= 1'b1;
                    stage <= IDLE;
                end
                default: stage <= IDLE;
            endcase

            if (wr && !reg_addr[6]) begin
                case (reg_addr[2:0])
                    3'd0: frequency[write_voice][7:4] <= reg_data[3:0];
                    3'd1: frequency[write_voice][3:0] <= reg_data[3:0];
                    3'd2: frequency[write_voice][15:12] <= reg_data[3:0];
                    3'd3: frequency[write_voice][11:8] <= reg_data[3:0];
                    3'd4: repeating[write_voice] <= reg_data[4];
                    3'd7: volume[write_voice] <= reg_data[7:4];
                    default: ;
                endcase
            end
            if (wr && reg_addr[6]) begin
                case (reg_addr[2:0])
                    3'd0: start_regs[write_voice][3:0] <= reg_data[3:0];
                    3'd1: start_regs[write_voice][7:4] <= reg_data[3:0];
                    3'd2: start_regs[write_voice][11:8] <= reg_data[3:0];
                    3'd3: start_regs[write_voice][15:12] <= reg_data[3:0];
                    3'd4: start_regs[write_voice][19:16] <= reg_data[3:0];
                    3'd5: start_regs[write_voice][21:20] <= reg_data[1:0];
                    3'd7: begin
                        enabled[write_voice] <= 1'b1;
                        retriggered[write_voice] <= 1'b1;
                        start_active[write_voice] <= start_regs[write_voice];
                        position[write_voice] <= 22'd0;
                        bank[write_voice] <= reg_data[1:0];
                    end
                    default: ;
                endcase
            end
        end
    end
endmodule
