// SPDX-License-Identifier: GPL-2.0-only
#define main greedy_main
#include "greedy.cpp"
#undef main
struct Change {
    double gain;
    int a, b, c;
    bool operator<(const Change &o) const {
        return tie(gain, a, b, c) < tie(o.gain, o.a, o.b, o.c);
    }
};
int main() {
    load();
    Policy p, changed;
    changed.set();
    int x;
    ifstream input("greedy.ids");
    while (input >> x)
        p.set(x);
    M expected;
    ofstream out("local.csv");
    out << setprecision(12) << "round,bytes,count,";
    for (int i = 0; i < phases; i++)
        out << "misses" << i << ",";
    out << "TX,RX,UDP_TX,UDP_RX,objective,flip1,flip2,flip3,gain\n";
    for (int iter = 0;; iter++) {
#pragma omp parallel for schedule(dynamic)
        for (int j = 0; j < S; j++)
            if ((sets[j].has & changed).any())
                sets[j].refresh(p);
        M base, d[K + 1];
        for (auto &s : sets) {
            base += s.base;
            for (int i = 1; i <= K; i++)
                d[i] += s.delta[i];
        }
        if (iter)
            for (int j = 0; j < phases; j++)
                assert(base.a[j] == expected.a[j]);
        vector<int> in, ex;
        double g[K + 1] = {};
        int len[K + 1] = {};
        for (int i = 1; i <= K; i++) {
            g[i] = score(d[i]);
            len[i] = p[i] ? -int(sec[i].n) : int(sec[i].n);
            if (p[i])
                ex.push_back(i);
            else if (g[i] > 0)
                in.push_back(i);
        }
        int raw = 0;
        for (int i : ex)
            raw += sec[i].n;
        set<Change> q[3];
        auto offer = [&](int type, int a, int b = 0, int c = 0) {
            if (raw + len[a] + len[b] + len[c] > B)
                return;
            Change z{g[a] + g[b] + g[c], a, b, c};
            auto &h = q[type];
            if (h.size() >= 24 && z < *h.begin())
                return;
            Policy t = p;
            t.flip(a);
            if (b)
                t.flip(b);
            if (c)
                t.flip(c);
            if (used(t) > B)
                return;
            h.insert(z);
            if (h.size() > 24)
                h.erase(h.begin());
        };
        for (int i : in) {
            offer(0, i);
            for (int j : ex)
                offer(0, i, j);
        }
        for (int j : ex)
            offer(0, j);
        sort(in.begin(), in.end(), [&](int a, int b) { return g[a] / len[a] > g[b] / len[b]; });
        if (in.size() > 120)
            in.resize(120);
        for (int i : in)
            for (int j : ex) {
                for (int k : ex)
                    if (k > j)
                        offer(1, i, j, k);
                for (int k : in)
                    if (k > i)
                        offer(2, i, j, k);
            }
        vector<Change> moves;
        for (auto &h : q)
            moves.insert(moves.end(), h.begin(), h.end());
        vector<M> gains(moves.size());
#pragma omp parallel for schedule(dynamic)
        for (size_t h = 0; h < moves.size(); h++) {
            auto z = moves[h];
            Policy flip;
            flip.set(z.a);
            if (z.b)
                flip.set(z.b);
            if (z.c)
                flip.set(z.c);
            Policy t = p ^ flip;
            for (auto &s : sets) {
                auto common = s.has & flip;
                if (!common.any())
                    continue;
                if (common.count() == 1)
                    gains[h] += s.delta[common._Find_first()];
                else
                    gains[h] += s.base - s.run(t);
            }
        }
        int best = -1;
        double gain = 1e-8;
        if (iter < 24)
            for (int i = 0; i < int(gains.size()); i++)
                if (score(gains[i]) > gain) {
                    best = i;
                    gain = score(gains[i]);
                }
        out << iter << "," << used(p) << "," << p.count();
        printM(out, base);
        if (best < 0) {
            out << ",0,0,0,0" << endl;
            break;
        }
        auto z = moves[best];
        out << "," << z.a << "," << z.b << "," << z.c << "," << gain << endl;
        expected = base - gains[best];
        changed.reset();
        changed.set(z.a);
        if (z.b)
            changed.set(z.b);
        if (z.c)
            changed.set(z.c);
        p ^= changed;
    }
    save(p, "candidate");
}
