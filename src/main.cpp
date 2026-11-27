// main.cpp -- VGM player harness for the psg RTL core (Verilator).
// Usage: psg_sim INPUT.vgm --output OUT.wav [--ym|--ay]
// Reads AY8910 writes (VGM command 0xA0) and waits, steps the RTL at
// the chip clock from the VGM header, and writes a 44.1 kHz mono WAV.

#include "Vpsg.h"
#include "verilated.h"
#include <cstdio>
#include <cstdint>
#include <cstring>
#include <cstdlib>
#include <vector>
#include <string>

static uint32_t rd32(const std::vector<uint8_t>& d, size_t off) {
    return (uint32_t)d[off] | ((uint32_t)d[off+1] << 8) |
           ((uint32_t)d[off+2] << 16) | ((uint32_t)d[off+3] << 24);
}

struct Event { uint32_t sample; uint8_t reg; uint8_t data; };

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    const char* in_path = nullptr;
    const char* out_path = nullptr;
    int ym_override = -1;
    for (int i = 1; i < argc; i++) {
        if (!strcmp(argv[i], "--output") && i + 1 < argc) out_path = argv[++i];
        else if (!strcmp(argv[i], "--ym")) ym_override = 1;
        else if (!strcmp(argv[i], "--ay")) ym_override = 0;
        else if (argv[i][0] != '-') in_path = argv[i];
    }
    if (!in_path || !out_path) {
        fprintf(stderr, "usage: psg_sim INPUT.vgm --output OUT.wav [--ym|--ay]\n");
        return 1;
    }
    FILE* f = fopen(in_path, "rb");
    if (!f) { fprintf(stderr, "cannot open %s\n", in_path); return 1; }
    std::vector<uint8_t> d;
    { uint8_t buf[65536]; size_t n; while ((n = fread(buf, 1, sizeof buf, f)) > 0) d.insert(d.end(), buf, buf + n); }
    fclose(f);
    if (d.size() < 0x40 || memcmp(d.data(), "Vgm ", 4)) { fprintf(stderr, "not a VGM file\n"); return 1; }

    uint32_t version = rd32(d, 0x08);
    uint32_t total_samples = rd32(d, 0x18);
    uint32_t ay_raw = (d.size() >= 0x78) ? rd32(d, 0x74) : 0;
    uint32_t clock = ay_raw & 0x3FFFFFFF;
    int ym = (ay_raw & 0x40000000) ? 1 : 0;
    if (ym_override >= 0) ym = ym_override;
    if (clock == 0) clock = 1789773;
    size_t pos = 0x40;
    if (version >= 0x150 && rd32(d, 0x34)) pos = 0x34 + rd32(d, 0x34);

    // ---- parse the command stream into timed register writes ----
    std::vector<Event> events;
    uint32_t t = 0;
    bool done = false;
    while (pos < d.size() && !done) {
        uint8_t c = d[pos];
        if (c == 0x66) { done = true; break; }
        else if (c == 0x61) { t += d[pos+1] | (d[pos+2] << 8); pos += 3; }
        else if (c == 0x62) { t += 735; pos += 1; }
        else if (c == 0x63) { t += 882; pos += 1; }
        else if (c >= 0x70 && c <= 0x7F) { t += (c & 0x0F) + 1; pos += 1; }
        else if (c >= 0x80 && c <= 0x8F) { t += (c & 0x0F); pos += 1; }
        else if (c == 0xA0) { events.push_back({t, (uint8_t)(d[pos+1] & 0x7F), d[pos+2]}); pos += 3; }
        else if (c == 0x67) { uint32_t sz = rd32(d, pos + 3); pos += 7 + sz; }
        else if (c == 0x68) { pos += 12; }
        else if (c == 0x50 || c == 0x4F) { pos += 2; }
        else if (c >= 0x51 && c <= 0x5F) { pos += 3; }
        else if (c >= 0xB0 && c <= 0xBF) { pos += 3; }
        else if (c >= 0xC0 && c <= 0xCF) { pos += 4; }
        else if (c == 0xD2) { pos += 4; }
        else if (c >= 0xD0 && c <= 0xDF) { pos += 4; }
        else if (c >= 0xE0 && c <= 0xEF) { pos += 5; }
        else if (c == 0x90 || c == 0x91 || c == 0x95) { pos += 5; }
        else if (c == 0x92) { pos += 6; }
        else if (c == 0x93) { pos += 4; }
        else if (c == 0x94) { pos += 2; }
        else { fprintf(stderr, "unsupported VGM command 0x%02X at 0x%zx\n", c, pos); return 1; }
    }
    uint32_t n_samples = total_samples ? total_samples : t;
    if (n_samples == 0) n_samples = t;
    fprintf(stderr, "clock=%u ym=%d events=%zu samples=%u\n", clock, ym, events.size(), n_samples);

    // ---- simulate ----
    Vpsg* top = new Vpsg;
    top->ym_mode = ym;
    top->wr = 0; top->addr = 0; top->din = 0;
    top->clk = 0; top->rst_n = 0;
    for (int i = 0; i < 8; i++) { top->clk = 0; top->eval(); top->clk = 1; top->eval(); }
    top->rst_n = 1;

    std::vector<int16_t> pcm;
    pcm.reserve(n_samples);
    uint64_t cycles_done = 0;
    size_t ev = 0;
    for (uint32_t s = 0; s < n_samples; s++) {
        // average the core output over this sample's chip cycles
        // (box-filter capture, like a DAC followed by a low-pass)
        uint64_t acc = 0;
        uint32_t acc_n = 0;
        while (ev < events.size() && events[ev].sample == s) {
            top->addr = events[ev].reg & 0x0F;
            top->din = events[ev].data;
            top->wr = 1;
            top->clk = 0; top->eval(); top->clk = 1; top->eval();
            top->wr = 0;
            cycles_done += 1;
            acc += top->mix; acc_n++;
            ev++;
        }
        uint64_t target = (uint64_t)(((unsigned __int128)(s + 1) * clock) / 44100);
        while (cycles_done < target) {
            top->clk = 0; top->eval(); top->clk = 1; top->eval();
            cycles_done++;
            acc += top->mix; acc_n++;
        }
        int v = acc_n ? (int)(acc / acc_n) * 36 : 0;
        if (v > 32767) v = 32767;
        pcm.push_back((int16_t)v);
    }
    delete top;

    // ---- write WAV (mono, 16-bit, 44100 Hz) ----
    FILE* o = fopen(out_path, "wb");
    if (!o) { fprintf(stderr, "cannot write %s\n", out_path); return 1; }
    uint32_t data_bytes = (uint32_t)pcm.size() * 2;
    auto w32 = [&](uint32_t x) { fputc(x & 0xFF, o); fputc((x >> 8) & 0xFF, o); fputc((x >> 16) & 0xFF, o); fputc((x >> 24) & 0xFF, o); };
    auto w16 = [&](uint16_t x) { fputc(x & 0xFF, o); fputc((x >> 8) & 0xFF, o); };
    fwrite("RIFF", 1, 4, o); w32(36 + data_bytes); fwrite("WAVE", 1, 4, o);
    fwrite("fmt ", 1, 4, o); w32(16); w16(1); w16(1); w32(44100); w32(88200); w16(2); w16(16);
    fwrite("data", 1, 4, o); w32(data_bytes);
    for (int16_t v : pcm) w16((uint16_t)v);
    fclose(o);
    fprintf(stderr, "wrote %s (%.2f s)\n", out_path, n_samples / 44100.0);
    return 0;
}
