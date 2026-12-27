// SPDX-License-Identifier: GPL-2.0-only
#include "common.h"
struct M {
    int64_t a[phases]{};
    M &operator+=(const M &b) {
        for (int i = 0; i < phases; i++)
            a[i] += b.a[i];
        return *this;
    }
    M operator-(const M &b) const {
        M c = *this;
        for (int i = 0; i < phases; i++)
            c.a[i] -= b.a[i];
        return c;
    }
};
// Traffic classes: TCP TX, TCP RX, UDP TX, UDP RX.
constexpr int classes = 4;
double volume[phases], weight[classes];
int kind[phases];
// Mean misses per MiB of one class, 0 without a capture of it.
double mean(M m, int c) {
    double total = 0;
    int count = 0;
    for (int i = 0; i < phases; i++)
        if (kind[i] == c) {
            total += m.a[i] / volume[i];
            count++;
        }
    return count ? total / count : 0;
}
double score(M m) {
    double total = 0;
    for (int c = 0; c < classes; c++)
        total += weight[c] * mean(m, c);
    return total;
}
struct LRU {
    u a = 0, b = 0;
    int hitcost(Event e) {
        u t = static_cast<u>(e);
        if (t == a)
            return 0;
        int miss = t != b && !(e & USER);
        b = a;
        a = t;
        return miss;
    }
    bool operator==(const LRU &y) const { return a == y.a && b == y.b; }
};
struct Alt {
    int id;
    LRU w;
};
struct Set {
    Stream v;
    M base, delta[K + 1];
    Policy has;
    M run(const Policy &p) const {
        M m;
        LRU w;
        int iv = 0;
        for (Event e : v) {
            if (e == RESET) {
                w = {};
                continue;
            }
            if (!e) {
                iv++;
                continue;
            }
            if (!p[section_id(e)]) {
                int cost = w.hitcost(e);
                if (iv & 1)
                    m.a[iv >> 1] += cost;
            }
        }
        return m;
    }
    void refresh(const Policy &p) {
        base = {};
        fill(begin(delta), end(delta), M{});
        Alt dif[K + 1];
        int cnt = 0, iv = 0;
        LRU w;
        for (Event e : v) {
            if (e == RESET) {
                w = {};
                cnt = 0;
                continue;
            }
            if (!e) {
                iv++;
                continue;
            }
            int i = section_id(e);
            LRU prior = w;
            int ref = p[i] ? 0 : w.hitcost(e);
            if (iv & 1)
                base.a[iv >> 1] += ref;
            bool seen = !i;
            for (int j = 0; j < cnt;) {
                auto &d = dif[j];
                bool match = d.id == i;
                seen |= match;
                int val = (p[i] != match) ? 0 : d.w.hitcost(e);
                if (iv & 1)
                    delta[d.id].a[iv >> 1] += ref - val;
                if (d.w == w)
                    d = dif[--cnt];
                else
                    j++;
            }
            if (!seen) {
                int val = p[i] ? prior.hitcost(e) : 0;
                if (iv & 1)
                    delta[i].a[iv >> 1] += ref - val;
                if (!(prior == w)) {
                    assert(cnt < K);
                    dif[cnt++] = {i, prior};
                }
            }
        }
    }
};
Set sets[S];
void load() {
    init();
    ifstream in("vol.txt");
    for (double &w : weight)
        assert(in >> w && w >= 0);
    for (int i = 0; i < phases; i++) {
        assert(in >> volume[i] >> kind[i]);
        assert(volume[i] > 0 && kind[i] >= 0 && kind[i] < classes);
    }
    FILE *f = fopen("sets.bin", "rb");
    assert(f);
    for (auto &s : sets) {
        u n;
        assert(fread(&n, 4, 1, f));
        s.v.resize(n);
        assert(fread(s.v.data(), sizeof(Event), n, f) == n);
        for (Event e : s.v)
            if (e != RESET)
                s.has.set(section_id(e));
    }
    fclose(f);
}
