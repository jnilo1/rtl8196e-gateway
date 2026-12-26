// SPDX-License-Identifier: GPL-2.0-only
#include "engine.h"
void save(Policy p, string name) {
    ofstream out(name + ".ids");
    for (int i = 1; i <= K; i++)
        if (p[i])
            out << i << " ";
    out << endl;
}
void printM(ostream &out, M m) {
    for (int64_t x : m.a)
        out << "," << x;
    for (int c = 0; c < classes; c++)
        out << "," << mean(m, c);
    out << "," << score(m);
}
int main() {
    load();
    Policy p, changed;
    changed.set();
    ofstream log("greedy.csv");
    log << setprecision(12) << "step,last,bytes,";
    for (int i = 0; i < phases; i++)
        log << "misses" << i << ",";
    log << "TX,RX,UDP_TX,UDP_RX,objective\n";
    M expect;
    int prev = 0;
    for (int step = 0;; step++) {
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
        if (step)
            for (int i = 0; i < phases; i++)
                assert(base.a[i] == expect.a[i]);
        log << step << "," << prev << "," << used(p);
        printM(log, base);
        log << endl;
        if (step == 0 || step == 1 || step % 25 == 0)
            save(p, "step" + to_string(step));
        double best = 0;
        int which = 0;
        int n = used(p);
        ofstream out;
        if (!step)
            out.open("initial.csv");
        if (!step) {
            out << setprecision(12) << "id,";
            for (int i = 0; i < phases; i++)
                out << "misses" << i << ",";
            out << "TX,RX,UDP_TX,UDP_RX,objective\n";
        }
        for (int i = 1; i <= K; i++) {
            if (!step) {
                out << i;
                printM(out, d[i]);
                out << "\n";
            }
            if (p[i] || score(d[i]) <= 0)
                continue;
            Policy t = p;
            t.set(i);
            int bytes = used(t);
            if (bytes > B)
                continue;
            double ratio = score(d[i]) / max(1, bytes - n);
            if (ratio > best) {
                best = ratio;
                which = i;
            }
        }
        if (!which) {
            save(p, "greedy");
            ofstream fin("final_deltas.csv");
            for (int i = 1; i <= K; i++) {
                fin << i;
                printM(fin, d[i]);
                fin << endl;
            }
            break;
        }
        expect = base - d[which];
        prev = which;
        p.set(which);
        changed.reset();
        changed.set(which);
    }
    return 0;
}
