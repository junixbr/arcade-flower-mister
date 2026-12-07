// SPDX-License-Identifier: GPL-2.0-or-later
module flower_roms (
    input  logic        clk,
    input  logic        wr,
    input  logic [17:0] write_addr,
    input  logic [7:0]  write_data,
    input  logic        rd,
    input  logic [17:0] read_addr,
    output logic [7:0]  read_data,

    input  logic [12:0] text_addr,
    output logic [7:0]  text_data,
    input  logic [13:0] tile_addr,
    output logic [15:0] tile_data,
    input  logic [13:0] sprite_addr,
    output logic [15:0] sprite_data,
    input  logic [7:0]  palette_addr,
    output logic [11:0] palette_data,
    input  logic [14:0] sample_addr,
    output logic [7:0]  sample_data,
    input  logic [13:0] volume_addr,
    output logic [7:0]  volume_data
);
    localparam integer PROGRAM = 0, TEXT = 1, TILE_LO = 2, TILE_HI = 3,
                       SPRITE_LO = 4, SPRITE_HI = 5, SAMPLES = 6, VOLUME = 7,
                       RED = 8, GREEN = 9, BLUE = 10, AUX = 11;

    function automatic integer bank_base(input integer bank);
        case (bank)
            PROGRAM:   bank_base = 'h00000;
            TEXT:      bank_base = 'h14000;
            TILE_LO:   bank_base = 'h16000;
            TILE_HI:   bank_base = 'h1a000;
            SPRITE_LO: bank_base = 'h1e000;
            SPRITE_HI: bank_base = 'h22000;
            SAMPLES:   bank_base = 'h26000;
            VOLUME:    bank_base = 'h2e000;
            RED:       bank_base = 'h32000;
            GREEN:     bank_base = 'h32100;
            BLUE:      bank_base = 'h32200;
            default:   bank_base = 'h32300;
        endcase
    endfunction

    logic [AUX:0] read_bank;
    logic [7:0] bank_data [0:AUX];

    genvar bank;
    generate
        for (bank = 0; bank <= AUX; bank = bank + 1) begin : storage
            localparam integer BASE = bank_base(bank);
            localparam integer LIMIT = (bank == AUX) ? 'h32820 : bank_base(bank + 1);
            localparam integer SIZE = LIMIT - BASE;
            localparam integer AW = $clog2(SIZE);

            wire [17:0] local_write = write_addr - 18'(BASE);
            wire [17:0] local_read = read_addr - 18'(BASE);
            wire wr_bank = wr && local_write < 18'(SIZE);
            wire rd_bank = rd && local_read < 18'(SIZE);
            wire [AW-1:0] normal_addr = (bank == TEXT) ? AW'(text_addr) :
                (bank == TILE_LO || bank == TILE_HI) ? AW'(tile_addr) :
                (bank == SPRITE_LO || bank == SPRITE_HI) ? AW'(sprite_addr) :
                (bank == SAMPLES) ? AW'(sample_addr) :
                (bank == VOLUME) ? AW'(volume_addr) :
                (bank == RED || bank == GREEN || bank == BLUE) ? AW'(palette_addr) : '0;

            always_ff @(posedge clk)
                read_bank[bank] <= rd_bank;

            flower_rom_bank #(.DEPTH(SIZE)) memory (
                .clk(clk),
                .wr(wr_bank),
                .write_addr(local_write[AW-1:0]),
                .write_data(write_data),
                .read_addr(rd_bank ? local_read[AW-1:0] : normal_addr),
                .read_data(bank_data[bank])
            );
        end
    endgenerate

    always_comb begin
        read_data = 8'd0;
        for (integer index = 0; index <= AUX; index++)
            read_data = read_data | (bank_data[index] & {8{read_bank[index]}});
    end

    assign sample_data = bank_data[SAMPLES];
    assign volume_data = bank_data[VOLUME];
    assign text_data = bank_data[TEXT];
    assign tile_data = {bank_data[TILE_LO], bank_data[TILE_HI]};
    assign sprite_data = {bank_data[SPRITE_LO], bank_data[SPRITE_HI]};
    assign palette_data = {bank_data[RED][3:0], bank_data[GREEN][3:0], bank_data[BLUE][3:0]};
endmodule
