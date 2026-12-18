// SPDX-License-Identifier: GPL-2.0-only
#include <bits/stdc++.h>
using namespace std;
using u = uint32_t;
constexpr int K = POOL_SIZE, B = 15872, S = 512;
static_assert(K > 0 && K < 32768);
constexpr int phases = PHASE_COUNT;
struct Sec {
    u a, n, g, old;
};
Sec sec[K + 1];
int owner[1 << 23];
void init() {
    FILE *f = fopen("pool.txt", "r");
    assert(f);
    for (int i = 1; i <= K; i++) {
        auto &s = sec[i];
        assert(fscanf(f, "%x%u%u%u", &s.a, &s.n, &s.g, &s.old) == 4);
        assert(s.a >= 0x80000000 && s.a + s.n <= 0x82000000 && s.n && s.g && !(s.g & (s.g - 1)));
        for (u x = 0; x < s.n; x += 4) {
            auto &entry = owner[(s.a + x - 0x80000000) / 4];
            assert(!entry);
            entry = i;
        }
    }
    fclose(f);
}
int id(u a) { return a - 0x80000000 < 33554432 ? owner[(a - 0x80000000) / 4] : 0; }
using Policy = bitset<K + 1>;
int used(const Policy &p) {
    int n = 0;
    for (int i = 1; i <= K; i++)
        if (p[i]) {
            auto s = sec[i];
            n = ((n + s.g - 1) & -s.g) + s.n;
        }
    return n;
}
using Event = uint64_t;
using Stream = vector<Event>;
constexpr Event USER = 1ull << 63;
constexpr Event RESET = 1ull << 62;
int section_id(Event e) { return (e >> 32) & 32767; }
