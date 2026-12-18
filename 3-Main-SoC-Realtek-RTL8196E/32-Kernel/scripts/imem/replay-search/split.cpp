// SPDX-License-Identifier: GPL-2.0-only
// Project RLX1 traces onto independent cache sets. A zero marks an interval
// boundary, while RESET starts a new boot with a cold cache.
#include "common.h"
#include <zlib.h>

Stream sets[S];
std::vector<bool> observed(K + 1);

u decode(const unsigned char *p) { return u(p[0]) | u(p[1]) << 8 | u(p[2]) << 16 | u(p[3]) << 24; }

void read_trace(const char *path, bool census) {
    gzFile file = gzopen(path, "rb");
    unsigned char buf[65536];
    assert(file && gzread(file, buf, 4) == 4 && std::string((char *)buf, 4) == "RLX1");
    for (;;) {
        int len = gzread(file, buf, sizeof(buf));
        assert(len >= 0 && len % 8 == 0);
        if (!len)
            break;
        for (int pos = 0; pos < len; pos += 8) {
            u code = decode(buf + pos), token = decode(buf + pos + 4);
            u pc = code & ~3u, count = (code & 3u) + 1;
            assert(token && (pc & 15) + 4 * count <= 16);
            auto &stream = sets[token % S];
            for (u i = 0; i < count; i++) {
                int section = id(pc + 4 * i);
                if (census) {
                    observed[section] = true;
                    continue;
                }
                Event e = (Event(section) << 32) | token | (pc < 0x80000000 ? USER : 0);
                if (stream.empty() || stream.back() != e)
                    stream.push_back(e);
            }
        }
    }
    assert(gzclose(file) == Z_OK);
}

int main(int argc, char **argv) {
    init();
    assert(argc >= 4 && (argc - 2) % 2 == 0);
    bool census = std::string(argv[1]) == "census";
    assert(census || std::string(argv[1]) == "split");
    for (int i = 2; i < argc; i += 2) {
        if (!census)
            for (auto &v : sets)
                v.push_back(RESET);
        if (!census) read_trace(argv[i], false);
        if (!census)
            for (auto &v : sets)
                v.push_back(0);
        read_trace(argv[i + 1], census);
        if (!census)
            for (auto &v : sets)
                v.push_back(0);
    }
    if (census) {
        for (int i = 1; i <= K; i++)
            if (observed[i])
                cout << i << '\n';
        return 0;
    }
    assert((argc - 2) / 2 == phases);
    FILE *out = fopen("sets.bin", "wb");
    assert(out);
    for (auto &v : sets) {
        assert(v.size() <= UINT32_MAX);
        u n = v.size();
        assert(fwrite(&n, 4, 1, out) == 1);
        assert(fwrite(v.data(), sizeof(Event), n, out) == n);
    }
    assert(!fclose(out));
}
