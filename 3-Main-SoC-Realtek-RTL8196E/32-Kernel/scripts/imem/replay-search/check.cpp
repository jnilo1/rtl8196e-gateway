// SPDX-License-Identifier: GPL-2.0-only
#include "engine.h"
int main() {
    load();
    for (string name : {"step0", "candidate"}) {
        Policy p;
        ifstream in(name + ".ids");
        int j;
        assert(in);
        while (in >> j)
            p.set(j);
        long checked = 0;
#pragma omp parallel for schedule(dynamic) reduction(+ : checked)
        for (int z = 0; z < S; z++) {
            auto &s = sets[z];
            s.refresh(p);
            M m = s.run(p);
            for (int a = 0; a < phases; a++)
                assert(m.a[a] == s.base.a[a]);
            for (int i = 1; i <= K; i++)
                if (s.has[i]) {
                    auto alt = p;
                    alt.flip(i);
                    M d = m - s.run(alt);
                    for (int a = 0; a < phases; a++)
                        assert(d.a[a] == s.delta[i].a[a]);
                    checked++;
                }
        }
        cout << name << " set/section comparisons " << checked << endl;
    }
}
