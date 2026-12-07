// SPDX-License-Identifier: GPL-2.0-or-later
#ifndef FLOWER_SCENE_H
#define FLOWER_SCENE_H

#include <algorithm>
#include <array>
#include <cstdint>
#include <cstdlib>
#include <vector>

struct FlowerScene {
    static constexpr uint8_t bg_scroll = 5;
    static constexpr uint8_t fg_scroll = 11;

    struct Sprite {
        unsigned code;
        unsigned zoom_x;
        unsigned zoom_y;
        unsigned columns;
        unsigned rows;
        unsigned color;
        bool flip_x;
        bool flip_y;
        int x_raw;
        int y_raw;
    };

    std::array<uint8_t, 0x200> bg{}, fg{};
    std::array<uint8_t, 0x800> text{};
    std::array<Sprite, 63> sprites{};
    std::array<uint8_t, 63 * 8> records{};

    explicit FlowerScene(bool readable = false) : readable(readable) {
        if (readable) {
            for (unsigned i = 0; i < 256; ++i) {
                bg[i] = 1;
                fg[i + 256] = 0x40;
            }

            for (unsigned i = 0; i < sprites.size(); ++i)
                sprites[i] = Sprite{0, 7, 7, 1, 1, 0, false, false, 0, 0};
            for (unsigned i = 0; i < 3; ++i)
                sprites[i] = Sprite{16 + 32 * i, 7, 7, 2, 2, 1 + i, false, false,
                                    79 + 88 * int(i), 145};
            for (unsigned x = 1; x < 15; ++x) {
                fg[4 * 16 + x] = 2;
                fg[11 * 16 + x] = 2;
            }
            encode_sprites();
            return;
        }
        for (unsigned i = 0; i < 256; ++i) {
            bg[i] = 1 + (i % 13);
            bg[i + 256] = uint8_t((2 + i % 4) << 4);
            fg[i] = (i % 5 == 0) ? 48 + i % 11 : 0;
            fg[i + 256] = uint8_t((6 + i % 3) << 4);
        }
        for (unsigned i = 0; i < 1024; ++i) {
            text[i] = (i % 7 == 0 || (i >= 960 && i % 6 == 2)) ? 1 + i % 5 : 0;
            text[i + 1024] = uint8_t((45 + i % 11) << 2);
        }
        for (unsigned i = 0; i < sprites.size(); ++i) {
            auto& s = sprites[i];
            s = Sprite{(0xff + 5 * i) & 255, 7, 7, 2, 2, 9 + i % 5,
                       (i & 1) != 0, (i & 2) != 0, 90 + int(i % 23) * 7, 0};
            if (i < 8) {
                s.zoom_x = i;
                s.zoom_y = 7 - i;
                s.columns = 1 + i % 2;
                s.rows = 1 + (i / 2) % 2;
                s.x_raw = 31 + int(i) * 36;
            }
            if (i == 61)
                s.x_raw = 0xff80;
            if (i == 62)
                s.x_raw = 317;
            const int height = 2 * (s.zoom_y + 1);
            const int inset = (16 - height) / (s.rows == 2 ? 1 : 2);
            s.y_raw = 241 - 102 - (s.rows == 2 ? 16 : 0) + inset;

        }
        encode_sprites();
    }

    void encode_sprites() {
        for (unsigned i = 0; i < sprites.size(); ++i) {
            const auto& s = sprites[i];
            const unsigned offset = i * 8;
            records[offset] = uint8_t(s.y_raw);
            records[offset + 1] = (s.code & 63) | (s.flip_x ? 0x40 : 0) | (s.flip_y ? 0x80 : 0);
            records[offset + 2] = ((s.code >> 6) & 1) | ((s.code >> 4) & 8);
            records[offset + 3] = (s.rows - 1) * 128 + s.zoom_y * 16 +
                                  (s.columns - 1) * 8 + s.zoom_x;
            records[offset + 4] = uint8_t(s.x_raw);
            records[offset + 5] = uint8_t(s.x_raw >> 8);
            records[offset + 6] = uint8_t(s.color << 4);
        }
    }

    unsigned tile_pen(unsigned code, unsigned x, unsigned y) const {
        if (readable && code)
            return code == 1 ? unsigned(x == 0 || y == 0) : (y == 8 ? 2 : 15);
        return code ? (code + x / 2 + 3 * (y / 2)) & 15 : 15;
    }

    unsigned sprite_pen(unsigned code, unsigned x, unsigned y) const {
        if (readable) {
            if (code < 16 || code >= 112)
                return 15;
            const unsigned part = (code - 16) % 32;
            const int dx = 2 * int(x + ((part & 8) ? 16 : 0)) - 31;
            const int dy = 2 * int(y + ((part & 1) ? 16 : 0)) - 31;
            switch ((code - 16) / 32) {
                case 0: return dx * dx + dy * dy <= 29 * 29 ? 1 : 15;
                case 1: return std::abs(dx) <= 27 && std::abs(dy) <= 27 ? 1 : 15;
                default: return dy >= -29 && dy <= 27 && 2 * std::abs(dx) <= dy + 29 ? 1 : 15;
            }
        }
        return (3 * code + x + 5 * y + x / 4) & 15;
    }

    static unsigned text_pen(unsigned code, unsigned x, unsigned y) {
        return code ? (code + x + 2 * y) & 3 : 3;
    }

    std::array<uint8_t, 3> palette(unsigned index) const {
        if (readable) {
            switch (index) {
                case 1: return {2, 3, 5};
                case 0x11: return {3, 13, 14};
                case 0x21: return {15, 11, 3};
                case 0x31: return {13, 6, 12};
                case 0x42: return {4, 6, 9};
                default: return {1, 2, 3};
            }
        }
        return {uint8_t(index / 16), uint8_t(index % 16), uint8_t(((index >> 2) ^ (index >> 4)) & 15)};
    }

    static uint8_t expand(uint8_t nibble) {
        constexpr std::array<unsigned, 4> weights{14, 31, 67, 143};
        unsigned value = 0;
        for (unsigned i = 0; i < weights.size(); ++i)
            if (nibble & (1u << i))
                value += weights[i];
        return uint8_t(value);
    }

    void pack(std::vector<uint8_t>& image) const {
        for (unsigned code = 0; code < 256; ++code) {
            for (unsigned y = 0; y < 8; ++y) {
                for (unsigned x = 0; x < 8; ++x) {
                    const unsigned offset = 0x14000 + code * 16 + y * 2 + x / 4;
                    const unsigned bit = 3 - x % 4;
                    const unsigned pen = text_pen(code, x, y);
                    image.at(offset) |= ((pen & 2) << (bit + 3)) | ((pen & 1) << bit);
                }
            }
            for (unsigned y = 0; y < 16; ++y) {
                for (unsigned x = 0; x < 16; ++x) {
                    const unsigned offset = code * 64 + (x >= 8 ? 16 : 0) +
                                            (y >= 8 ? 32 : 0) + 2 * (y % 8) + ((x % 8) / 4);
                    const unsigned bit = 3 - x % 4;
                    pack_4bpp(image, 0x16000 + offset, bit, tile_pen(code, x, y));
                    pack_4bpp(image, 0x1e000 + offset, bit, sprite_pen(code, x, y));
                }
            }
        }
        for (unsigned addr = 0x14000; addr < 0x26000; ++addr)
            image[addr] ^= 0xff;

        for (unsigned entry = 0; entry < 256; ++entry) {
            const auto nibble = palette(entry);
            for (unsigned channel = 0; channel < nibble.size(); ++channel)
                image.at(0x32000 + 256 * channel + entry) = 0xa0 | nibble[channel];
        }
    }

    std::vector<uint8_t> reference_frame(bool flipped) const {
        std::vector<uint8_t> indices(288 * 224);
        for (unsigned y = 16; y < 240; ++y) {
            for (unsigned x = 0; x < 288; ++x) {
                const auto background = layer_pixel(bg, x, y, bg_scroll);
                const auto foreground = layer_pixel(fg, x, y, fg_scroll);
                indices[(y - 16) * 288 + x] = (foreground & 15) == 15 ? background : foreground;
            }
        }
        for (auto it = sprites.rbegin(); it != sprites.rend(); ++it)
            draw_sprite(indices, *it, flipped);

        for (unsigned y = 16; y < 240; ++y) {
            for (unsigned x = 0; x < 288; ++x) {
                const int col = int(x / 8) - 2;
                const unsigned row = y / 8;
                const unsigned index = (col < 0 || col >= 32) ?
                    (unsigned(col) & 31) * 32 + row : row * 32 + unsigned(col);
                const unsigned pen = text_pen(text[index], x % 8, y % 8);
                if (pen != 3)
                    indices[(y - 16) * 288 + x] = uint8_t((text[index + 1024] & 0xfc) | pen);
            }
        }

        std::vector<uint8_t> rgb;
        rgb.reserve(indices.size() * 3);
        for (unsigned i = 0; i < indices.size(); ++i) {
            const auto index = indices[flipped ? indices.size() - i - 1 : i];
            for (auto channel : palette(index))
                rgb.push_back(expand(channel));
        }
        return rgb;
    }

private:
    bool readable;

    static void pack_4bpp(std::vector<uint8_t>& image, unsigned offset, unsigned bit, unsigned pen) {
        image.at(offset) |= ((pen & 8) << (bit + 1)) | (((pen >> 2) & 1) << bit);
        image.at(offset + 0x4000) |= ((pen & 2) << (bit + 3)) | ((pen & 1) << bit);
    }

    uint8_t layer_pixel(const std::array<uint8_t, 512>& vram,
                               unsigned x, unsigned y, unsigned scroll) const {
        const unsigned u = (x - 16) & 255;
        const unsigned v = (y + scroll) & 255;
        const unsigned index = v / 16 * 16 + u / 16;
        return uint8_t((vram[index + 256] & 0xf0) | tile_pen(vram[index], u % 16, v % 16));
    }

    void draw_sprite(std::vector<uint8_t>& indices, const Sprite& s, bool flip_screen) const {
        const int px = 2 * (s.zoom_x + 1);
        const int py = 2 * (s.zoom_y + 1);
        const int dx = (16 << 16) / px;
        const int dy = (16 << 16) / py;
        int x = s.x_raw - 39;
        int y = 241 - s.y_raw;
        if (flip_screen) {
            x = 288 - (x + 16 * int(s.columns));
            y -= 2;
        }
        if (s.rows == 2)
            y -= 16;
        x += (16 - px) / (s.columns == 2 ? 1 : 2);
        y += (16 - py) / (s.rows == 2 ? 1 : 2);

        for (unsigned row = 0; row < s.rows; ++row) {
            for (unsigned col = 0; col < s.columns; ++col) {
                const unsigned code = (s.code + 8 * (s.flip_x ? s.columns - 1 - col : col) +
                                       (s.flip_y ? s.rows - 1 - row : row)) & 255;
                for (int j = 0; j < py; ++j) {
                    const int dest_y = y + int(row) * py + j;
                    if (dest_y < 16 || dest_y >= 240)
                        continue;
                    for (int i = 0; i < px; ++i) {
                        const int dest_x = x + int(col) * px + i;
                        if (dest_x < 0 || dest_x >= 288)
                            continue;
                        const unsigned source_x = ((s.flip_x ? px - 1 - i : i) * dx) >> 16;
                        const unsigned source_y = ((s.flip_y ? py - 1 - j : j) * dy) >> 16;
                        const unsigned pen = sprite_pen(code, source_x, source_y);
                        if (pen != 15)
                            indices[(dest_y - 16) * 288 + dest_x] = uint8_t(s.color * 16 + pen);
                    }
                }
            }
        }
    }
};

#endif
