// SPDX-License-Identifier: GPL-2.0-only
#include "engine.h"
int main(int argc, char **argv) {
    load();
    for (int i = 1; i < argc; i++) {
        Policy p;
        ifstream file(argv[i]);
        assert(file);
        int section;
        while (file >> section) {
            assert(section > 0 && section <= K);
            p.set(section);
        }
        M total;
        for (auto &set : sets)
            total += set.run(p);
        cout << argv[i];
        for (auto n : total.a)
            cout << "," << n;
        cout << "\n";
    }
}
