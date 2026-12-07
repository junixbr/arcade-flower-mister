// SPDX-License-Identifier: GPL-2.0-or-later
#include "Vflower_top.h"
#include "flower_scene.h"

#include <algorithm>
#include <array>
#include <cstdint>
#include <fstream>
#include <iomanip>
#include <initializer_list>
#include <iostream>
#include <stdexcept>
#include <string>
#include <vector>

namespace {
constexpr unsigned width = 288;
constexpr unsigned height = 224;
constexpr unsigned htotal = 384;
constexpr unsigned vtotal = 264;
constexpr unsigned pixel_divider = 12;
constexpr unsigned image_size = 0x32820;
constexpr unsigned dip_index = 254;

constexpr std::array<unsigned, 22> boundaries{
    0x00000, 0x08000, 0x10000, 0x14000, 0x16000, 0x18000,
    0x1a000, 0x1c000, 0x1e000, 0x20000, 0x22000, 0x24000,
    0x26000, 0x2e000, 0x32000, 0x32100, 0x32200, 0x32300,
    0x32500, 0x32700, 0x32720, image_size
};

void check(bool condition, const char* message) {
    if (!condition)
        throw std::runtime_error(message);
}

void save_ppm(const char* path, const std::vector<uint8_t>& rgb) {
    check(rgb.size() == width * height * 3, "visible frame size mismatch");
    std::ofstream ppm(path, std::ios::binary);
    ppm << "P6\n" << width << " " << height << "\n255\n";
    ppm.write(reinterpret_cast<const char*>(rgb.data()), rgb.size());
    ppm.close();
    check(static_cast<bool>(ppm), "failed to write PPM frame");
}

void append_pixel(std::vector<uint8_t>& rgb, uint32_t pixel) {
    rgb.push_back(static_cast<uint8_t>(pixel >> 16));
    rgb.push_back(static_cast<uint8_t>(pixel >> 8));
    rgb.push_back(static_cast<uint8_t>(pixel));
}

void tick(Vflower_top& dut) {
    dut.clk = 0;
    dut.eval();
    dut.clk = 1;
    dut.eval();
    dut.clk = 0;
    dut.eval();
}

void write_byte(Vflower_top& dut, unsigned addr, uint8_t data) {
    dut.ioctl_wr = 1;
    dut.ioctl_addr = addr;
    dut.ioctl_dout = data;
    tick(dut);
    dut.ioctl_wr = 0;
}

void finish(Vflower_top& dut) {
    dut.ioctl_download = 0;
    tick(dut);
}

void reset(Vflower_top& dut) {
    dut.ioctl_download = 0;
    dut.ioctl_wr = 0;
    dut.ioctl_index = 0;
    dut.ioctl_addr = 0;
    dut.ioctl_dout = 0;
    dut.rom_read = 0;
    dut.rom_addr = 0;
    dut.p1_n = 0xff;
    dut.p2_n = 0xff;
    dut.coin1_n = 1;
    dut.start1_n = 1;
    dut.start2_n = 1;
    dut.run_reset = 0;
    dut.reset = 1;
    tick(dut);
    dut.reset = 0;
    dut.eval();
}

void send_dips(Vflower_top& dut, uint16_t value, unsigned count) {
    const auto old_dips = dut.dips;
    dut.ioctl_download = 1;
    dut.ioctl_index = dip_index;
    write_byte(dut, 0, static_cast<uint8_t>(value));
    write_byte(dut, 1, static_cast<uint8_t>(value >> 8));
    for (unsigned addr = 2; addr < count; ++addr)
        write_byte(dut, addr, 0xa5);
    check(dut.dips == old_dips, "DIP changed before transfer commit");
    finish(dut);
}

uint8_t sample_byte(unsigned addr, unsigned seed) {
    const auto region = std::upper_bound(boundaries.begin(), boundaries.end(), addr)
                      - boundaries.begin();
    return static_cast<uint8_t>((addr * 29) ^ (addr >> 5) ^ (region * 37) ^ seed);
}

void send_image(Vflower_top& dut, unsigned seed, unsigned byte_count) {
    dut.ioctl_index = 0;
    dut.ioctl_download = 1;
    write_byte(dut, 0, sample_byte(0, seed));
    check(dut.load_busy && dut.arcade_reset && !dut.rom_valid, "new image remained playable");
    for (unsigned addr = 1; addr < byte_count; ++addr) {
        if ((addr % 4096) == 0)
            tick(dut);
        write_byte(dut, addr, sample_byte(addr, seed));
    }
    finish(dut);
}

void verify_image(Vflower_top& dut, unsigned seed) {
    for (unsigned addr = 0; addr < image_size; ++addr) {
        dut.rom_read = 1;
        dut.rom_addr = addr;
        tick(dut);
        uint8_t expected = sample_byte(addr, seed);
        if (addr >= 0x14000 && addr < 0x26000)
            expected ^= 0xff;
        if (dut.rom_data != expected)
            throw std::runtime_error("ROM data mismatch at byte " + std::to_string(addr));
    }
    dut.rom_read = 0;
}

void wait_for_verify(Vflower_top& dut) {
    check(dut.load_busy && !dut.rom_valid, "ROM was published before verification");
    for (unsigned cycle = 0; cycle <= image_size + 2 && dut.load_busy; ++cycle)
        tick(dut);
    check(dut.rom_valid && !dut.load_busy && !dut.load_error, "valid image failed verification");
}

void test_loader(Vflower_top& dut) {
    check(dut.arcade_reset && !dut.rom_valid && dut.dips == 0x9dff, "invalid reset state");

    dut.ioctl_download = 1;
    write_byte(dut, 0x40000, 0xba);
    write_byte(dut, 0, 0x12);
    finish(dut);
    check(dut.load_error && !dut.rom_valid, "out-of-range write was accepted");

    send_image(dut, 0x11, 64);
    check(dut.load_error && !dut.load_busy && dut.arcade_reset, "short image was accepted");

    send_image(dut, 0x22, image_size + 1);
    check(dut.load_error && !dut.load_busy && !dut.rom_valid, "overlong image was accepted");

    send_image(dut, 0x39, image_size);
    send_dips(dut, 0xa5f7, 8);
    check(dut.dips == 0xa5f7 && dut.arcade_reset, "DIP transfer released reset too early");
    wait_for_verify(dut);
    check(!dut.arcade_reset, "valid ROM and DIPs did not release reset");

    send_dips(dut, 0x3344, 2);
    check(dut.dips == 0xa5f7 && !dut.arcade_reset, "partial DIP update altered running state");

    send_dips(dut, 0x5566, 8);
    check(dut.dips == 0x5566 && !dut.arcade_reset, "DIP update reset the running core");

    dut.run_reset = 1;
    tick(dut);
    check(dut.arcade_reset && dut.rom_valid && dut.dips == 0x5566, "soft reset discarded data");
    dut.run_reset = 0;
    tick(dut);

    send_image(dut, 0x67, image_size);
    wait_for_verify(dut);
    check(dut.arcade_reset, "new image booted using previous DIP transaction");
    send_dips(dut, 0x9dff, 8);
    check(dut.dips == 0x9dff && !dut.arcade_reset, "reload did not release reset");
    verify_image(dut, 0x67);

    std::cout << "ROM: " << image_size << " bytes checked across "
              << boundaries.size() - 1
              << " regions. Invalid transfers, reload, DIP commit and soft reset passed.\n";
}

class Z80Program {
public:
    Z80Program(std::vector<uint8_t>& image, unsigned base) : image(image), base(base) {}

    void at(uint16_t address) { cursor = address; }
    uint16_t address() const { return cursor; }

    void emit(std::initializer_list<uint8_t> bytes) {
        for (auto byte : bytes)
            image.at(base + cursor++) = byte;
    }

    void word(uint8_t opcode, uint16_t operand) {
        emit({opcode, static_cast<uint8_t>(operand), static_cast<uint8_t>(operand >> 8)});
    }

    void put(uint16_t address, uint8_t value) {
        emit({0x3e, value});
        word(0x32, address);
    }

    void copy(uint16_t source, uint16_t destination) {
        word(0x3a, source);
        word(0x32, destination);
    }

    void copy_block(uint16_t source, uint16_t destination, uint16_t size) {
        word(0x21, source);
        word(0x11, destination);
        word(0x01, size);
        emit({0xed, 0xb0});
    }

    void boot(uint16_t stack) {
        at(0x0000);
        word(0xc3, 0x0100);
        at(0x0100);
        emit({0xf3});
        word(0x31, stack);
        emit({0xed, 0x56});
    }

    void halt_loop() {
        const auto halt = address();
        emit({0x76});
        word(0xc3, halt);
    }

    void wait_byte(uint16_t address, uint8_t value) {
        const auto loop = cursor;
        word(0x3a, address);
        emit({0xfe, value});
        word(0xc2, loop);
    }

private:
    std::vector<uint8_t>& image;
    unsigned base;
    uint16_t cursor = 0;
};

std::vector<uint8_t> diagnostic_image() {
    std::vector<uint8_t> image(image_size, 0);
    Z80Program main(image, 0x00000);
    main.boot(0xdd00);
    main.put(0xe000, 0x13);
    main.put(0xf000, 0x22);
    main.put(0xf800, 0x33);
    main.put(0xde08, 0x5a);
    main.put(0xa001, 0x01);
    main.put(0xa004, 0x01);
    main.put(0xa004, 0x01);
    main.copy(0xa100, 0xe001);
    main.copy(0xa103, 0xe002);
    main.copy(0x4100, 0xe006);
    image[0x4100] = 0x4d;
    main.put(0xa400, 0x11);
    main.put(0xc000, 0x42);
    main.wait_byte(0xc001, 0x55);
    main.copy(0xf200, 0xe004);
    main.copy(0xfa00, 0xe005);
    main.emit({0xfb});
    main.halt_loop();
    main.at(0x0038);
    main.emit({0xf5});
    main.put(0xa002, 0x01);
    main.put(0xa002, 0x00);
    main.put(0xe010, 0x91);
    main.emit({0xf1, 0xfb, 0xed, 0x4d});
    main.at(0x0066);
    main.emit({0xf5});
    main.copy(0xa102, 0xe011);
    main.put(0xa400, 0x5c);
    main.emit({0xf1, 0xed, 0x45});

    Z80Program sub(image, 0x08000);
    sub.boot(0xdb00);
    sub.wait_byte(0xc000, 0x42);
    sub.copy(0xe000, 0xe003);
    sub.copy(0xa101, 0xf002);
    sub.copy(0xf000, 0xe012);
    sub.copy(0xf800, 0xe013);
    sub.copy(0xde08, 0xe014);
    sub.copy(0x7fff, 0xe007);
    image[0x0ffff] = 0x6c;
    sub.put(0xf200, 0x09);
    sub.put(0xfa00, 0x16);
    sub.put(0xc001, 0x55);
    sub.emit({0xfb});
    sub.halt_loop();
    sub.at(0x0038);
    sub.emit({0xf5});
    sub.put(0xa003, 0x01);
    sub.put(0xa003, 0x00);
    sub.put(0xf001, 0x92);
    sub.emit({0xf1, 0xfb, 0xed, 0x4d});

    Z80Program audio(image, 0x10000);
    audio.boot(0xc7ff);
    audio.put(0xc000, 0x99);
    audio.copy(0xc000, 0x8002);
    audio.copy(0x3fff, 0x8003);
    image[0x13fff] = 0x9a;
    audio.wait_byte(0x6000, 0x11);
    audio.copy(0x6000, 0x8000);
    audio.emit({0xfb});
    audio.halt_loop();
    audio.at(0x0038);
    audio.emit({0xf5});
    audio.put(0x4001, 0x01);
    audio.put(0x8007, 0x70);
    audio.emit({0xf1, 0xfb, 0xed, 0x4d});
    audio.at(0x0066);
    audio.emit({0xf5});
    audio.copy(0x6000, 0xa000);
    audio.copy(0x6000, 0xa001);
    audio.emit({0xf1, 0xed, 0x45});
    return image;
}

void test_cpus(Vflower_top& dut) {
    reset(dut);
    dut.p1_n = 0x7e;
    dut.p2_n = 0xbd;
    dut.start1_n = 0;

    const auto image = diagnostic_image();
    dut.ioctl_download = 1;
    for (unsigned addr = 0; addr < image.size(); ++addr)
        write_byte(dut, addr, image[addr]);
    finish(dut);
    wait_for_verify(dut);
    send_dips(dut, 0x9da7, 8);

    struct Write {
        unsigned cpu;
        uint16_t address;
        uint8_t data;
    };
    std::vector<Write> writes;
    unsigned coin_pulses = 0;
    auto run = [&](unsigned clocks) {
        for (unsigned cycle = 0; cycle < clocks; ++cycle) {
            tick(dut);
            coin_pulses += dut.coin_meter;
            if (dut.video_wr || dut.command_wr || dut.sound_wr) {
                writes.push_back({dut.trace_cpu, dut.trace_addr, dut.trace_data});
                const char* type = dut.video_wr ? "video" : dut.command_wr ? "latch" : "sound";
                std::cout << "Z80[" << static_cast<unsigned>(dut.trace_cpu) << "] " << type
                          << "[" << std::hex << std::setfill('0') << std::setw(4) << dut.trace_addr
                          << "] = " << std::setw(2) << static_cast<unsigned>(dut.trace_data)
                          << std::dec << '\n';
            }
        }
    };
    auto count = [&](unsigned cpu, uint16_t address, uint8_t data) {
        return std::count_if(writes.begin(), writes.end(), [&](const Write& write) {
            return write.cpu == cpu && write.address == address && write.data == data;
        });
    };

    dut.rom_read = 1;
    run(512);
    check(writes.empty(), "CPU wrote while program ROM was unavailable");
    dut.rom_read = 0;
    run(30000);
    for (const Write expected : std::initializer_list<Write>{
             {0, 0xe000, 0x13}, {0, 0xf000, 0x22}, {0, 0xf800, 0x33}, {0, 0xde08, 0x5a},
             {0, 0xe001, 0x7e}, {0, 0xe002, 0x9d}, {0, 0xe004, 0x09}, {0, 0xe005, 0x16},
             {0, 0xe006, 0x4d}, {1, 0xe007, 0x6c}, {2, 0x8003, 0x9a},
             {0, 0xa400, 0x11}, {1, 0xe003, 0x13}, {1, 0xf002, 0xbd}, {1, 0xe012, 0x22},
             {1, 0xe013, 0x33}, {1, 0xe014, 0x5a}, {1, 0xf200, 0x09}, {1, 0xfa00, 0x16},
             {2, 0x8000, 0x11}, {2, 0x8002, 0x99}}) {
        if (count(expected.cpu, expected.address, expected.data) != 1)
            throw std::runtime_error("missing or duplicate startup write " +
                                     std::to_string(expected.address));
    }
    check(dut.flip_screen && dut.fg_scroll == 0x09 && dut.bg_scroll == 0x16,
          "video control register state mismatch");
    check(coin_pulses == 1, "LS259 coin output did not count exactly one rising edge");
    check(count(2, 0xa000, 0x11) == 0, "masked sound command generated an NMI");

    run(800000);
    check(count(0, 0xe010, 0x91) != 0 && count(1, 0xf001, 0x92) != 0,
          "both game CPUs must service VBLANK IRQ");
    check(count(0, 0xe010, 0x91) == count(1, 0xf001, 0x92) &&
          count(0, 0xe010, 0x91) <= 1, "game CPU interrupt did not clear by LS259");
    check(count(2, 0x8007, 0x70) == 1, "periodic audio IRQ did not execute exactly once");
    check(count(2, 0xa000, 0x11) == 0, "NMI enable replayed an old sound command");

    dut.coin1_n = 0;
    run(4000);
    check(count(0, 0xe011, 0xa4) == 1 && count(0, 0xa400, 0x5c) == 1,
          "coin NMI or mixed DIP/control bits mismatch");
    check(count(2, 0xa000, 0x5c) == 1 && count(2, 0xa001, 0x5c) == 1,
          "audio NMI or command latch reread mismatch");
    check(count(2, 0x8007, 0x70) == 1, "audio IRQ was not cleared by the interrupt acknowledge");

    run(htotal * vtotal * pixel_divider);
    check(count(0, 0xe010, 0x91) == 2 && count(1, 0xf001, 0x92) == 2,
          "VBLANK IRQ did not rearm on the next frame");
    check(count(2, 0x8007, 0x70) == 2, "audio IRQ did not rearm on the next timer event");
    check(count(0, 0xe011, 0xa4) == 1 && count(2, 0xa000, 0x5c) == 1,
          "held coin input or latched command repeated an NMI");
    std::cout << "Z80: startup, shared RAM, WAIT, VBLANK, coin and sound interrupts passed.\n";
}

void test_raster(Vflower_top& dut, const char* output) {
    constexpr std::array<uint32_t, 8> colors{
        0xffffff, 0xffff00, 0x00ffff, 0x00ff00,
        0xff00ff, 0xff0000, 0x0000ff, 0x000000
    };
    reset(dut);

    unsigned pixel = 0;
    unsigned hsync_pixels = 0;
    unsigned vsync_pixels = 0;
    std::vector<uint8_t> rgb;
    rgb.reserve(width * height * 3);
    for (unsigned cycle = 1; cycle <= htotal * vtotal * pixel_divider; ++cycle) {
        check(dut.ce_pix == ((cycle % pixel_divider) == 0), "pixel enable cadence mismatch");
        if (dut.ce_pix) {
            const unsigned h = pixel % htotal;
            const unsigned v = pixel / htotal;
            const bool visible = h < width && v >= 16 && v < 240;
            check(dut.hcnt == h && dut.vcnt == v, "raster coordinate mismatch");
            check(dut.hblank == (h >= width), "horizontal blank mismatch");
            check(dut.vblank == (v < 16 || v >= 240), "vertical blank mismatch");
            check(dut.hsync == (h < 304 || h >= 336), "HSYNC mismatch");
            check(dut.vsync == (v < 248 || v >= 252), "VSYNC mismatch");
            check(dut.rgb == (visible ? colors[h / 36] : 0), "RGB or clipping mismatch");
            hsync_pixels += !dut.hsync;
            vsync_pixels += !dut.vsync;
            if (visible)
                append_pixel(rgb, dut.rgb);
            ++pixel;
        }
        tick(dut);
    }

    check(pixel == htotal * vtotal && dut.hcnt == 0 && dut.vcnt == 0, "frame did not wrap");
    check(hsync_pixels == 32 * vtotal && vsync_pixels == 4 * htotal, "sync totals mismatch");
    save_ppm(output, rgb);
    std::cout << "Video: " << htotal << "x" << vtotal
              << " raster, " << width << "x" << height << " visible: " << output << '\n';
}

void capture_scene(Vflower_top& dut, const FlowerScene& scene, bool flipped, const char* path) {
    constexpr unsigned frame_cycles = htotal * vtotal * pixel_divider;
    for (unsigned cycle = 0; cycle <= frame_cycles; ++cycle) {
        if (dut.hcnt == 0 && dut.vcnt == 0 && dut.ce_pix)
            break;
        tick(dut);
    }
    check(dut.hcnt == 0 && dut.vcnt == 0 && dut.ce_pix, "scene did not reach frame start");

    std::vector<uint8_t> rgb;
    rgb.reserve(width * height * 3);
    for (unsigned cycle = 0; cycle < frame_cycles; ++cycle) {
        if (dut.ce_pix && !dut.hblank && !dut.vblank)
            append_pixel(rgb, dut.rgb);
        tick(dut);
    }
    save_ppm(path, rgb);
    const auto reference = scene.reference_frame(flipped);
    if (rgb != reference) {
        const auto wrong = std::mismatch(rgb.begin(), rgb.end(), reference.begin()).first - rgb.begin();
        const auto pixel = wrong / 3;
        throw std::runtime_error(std::string(path) + " first pixel mismatch at (" +
                                 std::to_string(pixel % width) + "," +
                                 std::to_string(pixel / width + 16) + "), channel " +
                                 std::to_string(wrong % 3) + ": got " + std::to_string(rgb[wrong]) +
                                 ", expected " + std::to_string(reference[wrong]));
    }
    std::cout << path << ": " << width * height << " pixels match the scene reference\n";
}

constexpr unsigned sample_base = 0x26000;
constexpr unsigned volume_base = 0x2e000;
constexpr unsigned pcm_rate = 48000;
constexpr unsigned clocks_per_sample = 1536;

void fill_audio_demo(std::vector<uint8_t>& image, Z80Program& audio) {
    constexpr unsigned pitch[] = {75, 96, 114, 128, 128, 128, 128, 128};
    for (unsigned ch = 0; ch < 8; ++ch) {
        const unsigned base = 512 * ch;
        for (unsigned offset = 0; offset < 512; ++offset) {
            const int wave = int(offset % 128);
            image[sample_base + base + offset] = ch < 3 ?
                uint8_t(64 + (wave < 64 ? wave : 127 - wave) * 2) :
                uint8_t(offset < 256 ? 0 : offset < 500 ? 254 : 255);
        }

        const unsigned frequency = pitch[ch];
        const unsigned start = base << 7;
        const unsigned lower = 0x8000 + 8 * ch;
        const unsigned upper = 0xa000 + 8 * ch;
        audio.put(lower, (frequency >> 4) & 15);
        audio.put(lower + 1, frequency & 15);
        audio.put(lower + 2, frequency >> 12);
        audio.put(lower + 3, (frequency >> 8) & 15);
        audio.put(lower + 4, ch < 3 ? 0x10 : 0);
        audio.put(lower + 7, ch < 3 ? (5 - ch) << 4 : 0xf0);
        for (unsigned nibble = 2; nibble < 6; ++nibble)
            audio.put(upper + nibble, (start >> (4 * nibble)) & 15);
        audio.put(upper + 7, ch % 2 ? 3 : 1);
    }
    audio.put(0x4001, 1);
    audio.halt_loop();
    audio.at(0x0066);
    audio.word(0x3a, 0x6000);
    audio.put(0xa007, 0x00);
    audio.put(0xa027, 0x01);
    audio.emit({0xed, 0x45});

    for (unsigned addr = 0; addr < 0x4000; ++addr) {
        const int raw = int(addr & 255) - 128;
        const int vol = (addr >> 8) & 15;
        const int fractional = ((addr & 0x1000) && vol) ? 1 : 0;
        const int bank_bias = ((addr & 0x2000) && vol) ? -1 : 0;
        image[volume_base + addr] = uint8_t(std::clamp(
            128 + (raw * vol) / 15 + fractional + bank_bias, 0, 255));
    }
}

std::vector<uint8_t> scene_image(const FlowerScene& scene, bool automatic_flip, bool audio_demo = false) {
    std::vector<uint8_t> image(image_size, 0);
    scene.pack(image);
    Z80Program main(image, 0);
    Z80Program sub(image, 0x8000);
    Z80Program audio(image, 0x10000);
    main.boot(0xdd00);
    sub.boot(0xdb00);
    audio.boot(0xc7ff);
    sub.halt_loop();
    if (audio_demo)
        fill_audio_demo(image, audio);
    else
        audio.halt_loop();

    auto place = [&](const auto& data, uint16_t source, uint16_t destination) {
        std::copy(data.begin(), data.end(), image.begin() + source);
        main.copy_block(source, destination, static_cast<uint16_t>(data.size()));
    };
    place(scene.bg, 0x1000, 0xf800);
    place(scene.fg, 0x1200, 0xf000);
    place(scene.text, 0x1400, 0xe000);
    place(scene.records, 0x1c00, 0xde08);
    main.put(0xfa00, FlowerScene::bg_scroll);
    main.put(0xf200, FlowerScene::fg_scroll);
    main.put(0xa004, 0x01);
    if (automatic_flip) {
        main.put(0xc010, 180);
        main.put(0xc011, 0);
        main.emit({0xfb});
    }
    if (audio_demo) {

        const auto poll = main.address();
        main.copy(0xa100, 0xe7fc);
        main.copy(0xa101, 0xe7fd);
        main.copy(0xa102, 0xe7fe);
        main.copy(0xa103, 0xe7ff);
        main.word(0xc3, poll);
        main.at(0x0066);
        main.emit({0xf5});
        main.put(0xa400, 0x5c);
        main.emit({0xf1, 0xed, 0x45});
    } else {
        main.halt_loop();
    }

    if (automatic_flip) {

        main.at(0x0038);
        main.emit({0xf5});
        main.put(0xa002, 0x01);
        main.put(0xa002, 0x00);
        main.word(0x3a, 0xc010);
        main.emit({0x3d});
        main.word(0x32, 0xc010);
        main.word(0xc2, 0x0060);
        main.put(0xc010, 180);
        main.word(0x3a, 0xc011);
        main.emit({0xee, 0x01});
        main.word(0x32, 0xc011);
        main.word(0x32, 0xa001);
        check(main.address() <= 0x0060, "demo IRQ handler overlaps its exit");
        main.at(0x0060);
        main.emit({0xf1, 0xfb, 0xed, 0x4d});
    } else {
        main.at(0x0066);
        main.put(0xa001, 0x01);
        main.emit({0xed, 0x45});
    }
    return image;
}

void test_video(Vflower_top& dut, const char* normal, const char* flipped, bool readable = false) {
    reset(dut);
    const FlowerScene scene(readable);
    const auto image = scene_image(scene, false);

    dut.ioctl_download = 1;
    for (unsigned addr = 0; addr < image.size(); ++addr)
        write_byte(dut, addr, image[addr]);
    finish(dut);
    wait_for_verify(dut);
    send_dips(dut, 0x9dff, 8);

    for (unsigned cycle = 0; cycle < 1700000 && !dut.coin_meter; ++cycle)
        tick(dut);
    check(dut.coin_meter && !dut.flip_screen, "diagnostic CPU did not initialize the scene");
    capture_scene(dut, scene, false, normal);
    if (!flipped)
        return;

    dut.coin1_n = 0;
    for (unsigned cycle = 0; cycle < 4000 && !dut.flip_screen; ++cycle)
        tick(dut);
    check(dut.flip_screen, "diagnostic CPU did not set global flip");
    capture_scene(dut, scene, true, flipped);
}
struct AudioReference {
    struct Voice {
        std::array<uint8_t, 4> frequency{};
        std::array<uint8_t, 6> start{};
        uint32_t start_position = 0;
        uint32_t phase = 0;
        unsigned trigger = 0;
        unsigned volume = 0;
        bool repeat = false;
        bool active = false;
    };

    std::array<Voice, 8> voices{};
    bool cut = false, terminator = false, loop = false;

    void write(uint16_t address, uint8_t value) {
        auto& voice = voices[(address >> 3) & 7];
        const unsigned offset = address & 7;
        if ((address & 0x2000) != 0) {
            if (offset < voice.start.size())
                voice.start[offset] = value % 16;
            if (offset == 7) {
                voice.trigger = value % 4;
                voice.phase = 0;
                voice.active = true;
                voice.start_position = 0;
                for (auto nibble = voice.start.rbegin(); nibble != voice.start.rend(); ++nibble)
                    voice.start_position = voice.start_position * 16 + *nibble;
            }
        } else if (offset < voice.frequency.size()) {
            voice.frequency[offset] = value % 16;
        } else if (offset == 4) {
            voice.repeat = (value & 16) != 0;
        } else if (offset == 7) {
            voice.volume = value / 16;
        }
    }

    int sample(const std::vector<uint8_t>& image) {
        int mix = 0;
        for (auto& voice : voices) {
            if (!voice.active)
                continue;
            uint32_t address = (voice.start_position + voice.phase) / 128 % 32768;
            if (voice.repeat) {
                if (voice.trigger % 2 == 0) {
                    cut = true;
                    voice.active = false;
                    continue;
                }
                loop |= voice.phase / 128 >= 512;
                address = (voice.start_position / 65536 % 64) * 512 + voice.phase / 128 % 512;
            }
            const unsigned raw = image.at(sample_base + address);
            if (!voice.repeat && raw == 255) {
                terminator = true;
                voice.active = false;
                continue;
            }
            const unsigned lut_addr = ((voice.trigger / 2) * 32 + voice.phase / 64 % 2 * 16
                                        + voice.volume) * 256 + raw;
            mix += int(image.at(volume_base + lut_addr)) - 128;
            const auto& f = voice.frequency;
            voice.phase += f[2] * 4096 + f[3] * 256 + f[0] * 16 + f[1];
        }
        return std::clamp(mix * 96, -32768, 32767);
    }
};

void save_wav(const char* path, const std::vector<int>& samples) {
    std::ofstream wav(path, std::ios::binary);
    auto little_endian = [&](uint32_t value, unsigned bytes) {
        for (unsigned i = 0; i < bytes; ++i)
            wav.put(static_cast<char>(value >> (8 * i)));
    };
    const unsigned size = samples.size() * 2;
    wav.write("RIFF", 4);
    little_endian(36 + size, 4);
    wav.write("WAVEfmt ", 8);
    little_endian(16, 4);
    little_endian(1, 2);
    little_endian(1, 2);
    little_endian(pcm_rate, 4);
    little_endian(2 * pcm_rate, 4);
    little_endian(2, 2);
    little_endian(16, 2);
    wav.write("data", 4);
    little_endian(size, 4);
    for (int sample : samples)
        little_endian(static_cast<uint16_t>(sample), 2);
    wav.close();
    check(static_cast<bool>(wav), "failed to write the PCM WAV");
}

void test_audio(Vflower_top& dut, const char* path) {
    reset(dut);
    const auto image = scene_image(FlowerScene(true), true, true);
    dut.ioctl_download = 1;
    for (unsigned addr = 0; addr < image.size(); ++addr)
        write_byte(dut, addr, image[addr]);
    finish(dut);
    wait_for_verify(dut);
    send_dips(dut, 0x9dff, 8);

    constexpr unsigned count = 2 * pcm_rate;
    std::vector<int> samples;
    samples.reserve(count);
    AudioReference reference;
    unsigned next_tick = clocks_per_sample, last_pcm = 0;
    int expected = 0;
    bool clipped_high = false, clipped_low = false;
    std::array<bool, 4> input_seen{};
    const std::array<uint8_t, 4> expected_inputs{0xa6, 0xd9, 0x02, 0x62};
    for (unsigned cycle = 1; cycle <= (count + 1) * clocks_per_sample; ++cycle) {
        if (cycle == next_tick) {
            expected = reference.sample(image);
            next_tick += clocks_per_sample;
        }
        if (dut.sound_wr)
            reference.write(dut.trace_addr, dut.trace_data);
        if (cycle == 2000001) {
            dut.p1_n = expected_inputs[0];
            dut.p2_n = expected_inputs[1];
            dut.coin1_n = 0;
            dut.start1_n = 1;
            dut.start2_n = 0;

            dut.ioctl_download = 1;
            dut.ioctl_index = dip_index;
            dut.ioctl_wr = 1;
        }
        if (cycle >= 2000001 && cycle < 2000009) {
            dut.ioctl_addr = cycle - 2000001;
            dut.ioctl_dout = dut.ioctl_addr == 1 ? expected_inputs[3] : 0;
        } else if (cycle == 2000009) {
            dut.ioctl_download = 0;
            dut.ioctl_wr = 0;
        }
        tick(dut);

        if (dut.video_wr && dut.trace_addr >= 0xe7fc && dut.trace_addr <= 0xe7ff &&
            cycle > 2000009) {
            const unsigned port = dut.trace_addr - 0xe7fc;
            input_seen[port] |= dut.trace_data == expected_inputs[port];
        }
        if (!dut.pcm_valid)
            continue;
        check(cycle == (last_pcm ? last_pcm + clocks_per_sample : clocks_per_sample + 25),
              "unexpected sample cadence");
        last_pcm = cycle;
        const int actual = int(dut.pcm) - (dut.pcm & 0x8000 ? 65536 : 0);
        if (actual != expected)
            throw std::runtime_error("PCM mismatch at sample " + std::to_string(samples.size()) +
                                     ": actual " + std::to_string(actual) +
                                     ", expected " + std::to_string(expected));
        clipped_high |= actual == 32767;
        clipped_low |= actual == -32768;
        samples.push_back(actual);
        if (samples.size() == count)
            break;
    }
    check(samples.size() == count, "short PCM stream");
    check(reference.cut && reference.terminator && reference.loop, "audio mode did not run");
    check(clipped_high && clipped_low, "audio saturation did not run");
    check(std::all_of(input_seen.begin(), input_seen.end(), [](bool seen) { return seen; }),
          "Z80 did not read all player, cabinet and DIP inputs");
    save_wav(path, samples);
    std::cout << "Audio: " << count << " reference-matched samples at 48 kHz. "
                 "Both peaks clipped. Loop, terminator, key-off and controls passed.\n";
}
}

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    try {
        if (argc >= 2 && std::string(argv[1]) == "--export-video-demo") {
            check(argc == 3, "usage: Vflower_top --export-video-demo <output.bin>");
            const auto image = scene_image(FlowerScene{}, true);
            std::ofstream output(argv[2], std::ios::binary);
            output.write(reinterpret_cast<const char*>(image.data()), image.size());
            output.close();
            check(static_cast<bool>(output), "failed to export the diagnostic image");
            return 0;
        }
        if (argc == 3 && std::string(argv[1]) == "--export-av-demo") {
            const auto image = scene_image(FlowerScene(true), true, true);
            std::ofstream output(argv[2], std::ios::binary);
            output.write(reinterpret_cast<const char*>(image.data()), image.size());
            output.close();
            check(static_cast<bool>(output), "failed to export the audio/video demo");
            return 0;
        }
        Vflower_top dut;
        reset(dut);
        test_loader(dut);
        test_cpus(dut);
        test_raster(dut, argc > 1 ? argv[1] : "flower_bars.ppm");
        test_video(dut, argc > 2 ? argv[2] : "flower_scene.ppm",
                        argc > 3 ? argv[3] : "flower_scene_flip.ppm");
        test_video(dut, "flower_shapes.ppm", nullptr, true);
        test_audio(dut, "flower_audio.wav");
        dut.final();
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}
