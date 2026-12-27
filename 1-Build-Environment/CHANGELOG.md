# Changelog — Build Environment & Toolchain (RTL8196E Gateway)

All notable changes to the build environment and the Lexra MIPS cross-toolchain
are documented here. This covers `1-Build-Environment/` in its entirety:
`install_deps.sh`, `Dockerfile`, the Lexra toolchain build, the Realtek tools in
`11-realtek-tools/`, and the Silabs tools installer in `12-silabs-toolchain/`.
Until the [4.9.0] section the toolchain recipe was `10-lexra-toolchain/`; it
now lives in the platform repository rtl8196e-linux (`toolchain/`), whose history
continues there.

Toolchain component versions at each release:

| Release | crosstool-NG | binutils | GCC | musl | Linux headers |
|---------|--------------|----------|-----|------|---------------|
| v0 (2026-03-21) | — | — | — | — | — |
| v1.0.0 | 1.26.0 | 2.34 | 8.5.0 | 1.2.5 | 5.10.240 |
| v2.0.0 | 1.26.0 | 2.34 | 8.5.0 | 1.2.5 | 5.10.240 |
| v2.1.6 | 1.26.0 | 2.34 | 8.5.0 | 1.2.5 | 5.10.240 |
| **v3.0.0** | **1.28.0** | **2.45.1** | **15.2.0** | **1.2.6** | **6.16** |
| v4.9.0 | **1.29.0** | 2.45.1 | 15.2.0 | 1.2.6 | 6.16 |
| v4.9.2 | 1.29.0 | 2.45.1 | 15.2.0 | 1.2.6 | 6.16 |
| v4.9.3 | 1.29.0 | 2.45.1 | 15.2.0 | 1.2.6 | 6.16 |

v0 was a teardown-and-docs-only snapshot — no toolchain in the tree yet. The
toolchain entered the repository at v1.0.0 and was frozen on the GCC 8 /
binutils 2.34 / musl 1.2.5 line through the entire v1.x and v2.x series.

### Upstream review log

Since v3.0.0 the three generic components track Alpine Linux edge, so "is the
toolchain stale" is answered by comparing versions and patch sets against
aports rather than against upstream release announcements. Reviews are recorded
here so the next one starts from a date instead of from scratch.

| Reviewed | Alpine edge then | Verdict |
|---|---|---|
| 2026-09-03 | binutils 2.45.1-r1, GCC 15.2.0-r9, musl 1.2.6-r3 | No rebase. No upstream version moved since the v3.0.0 rebase. |
| 2026-12-15 | binutils 2.45.1-r1, GCC 15.2.0-r9, musl 1.2.6-r7 | No version moved. Three musl patches taken (popen race, `fstatat` NULL path, CVE-2026-107891); see [4.9.0]. |

Detail for 2026-09-03: binutils had no aports commit since 2025-11-22; the
eight GCC commits were all Alpine packaging (the `libgcc` / `libgcc-static`
split, a `libgcc_s.so` symlink added then reverted, a sanitizer header), which
a crosstool-NG build never sees — the `-r9` is package churn, not compiler
change. The single substantive item in the whole delta is musl's backport of
the upstream fix for a TOCTOU race in `popen`, and no shipped binary calls
`popen`. Nothing we carry has been dropped by Alpine, and the patches we do not
carry remain what the v3.0.0 filter excludes: other architectures and the Ada,
D, Go, sanitizer and locale runtimes.

Take the `popen` patch at the next toolchain rebuild rather than on its own: a
rebuild re-lays the kernel text, and placement alone has been measured on this
platform to move Ethernet throughput by several Mbit/s, so it costs a release
bench. Watch for an upstream **version** bump in edge — GCC 16, musl 1.2.7 —
not for `pkgrel` movement.

---

## [4.9.3] - 2026-12-27

_Component versions unchanged; the Lexra patch of GCC changes._

### Toolchain recipe of rtl8196e-linux v1.6.0 (fingerprint `47102b79` → `18e53922`)

`platform.pin` moves to rtl8196e-linux v1.6.0. Every toolchain built from the previous
recipe is refused until rebuilt (`LEXRA_REBUILD=1`), and every C or C++ program must be
compiled again:

- The compiler no longer puts an `ll` right after the load of its address. The RLX4181 does
  not wait for a load, so the program used a stale address and could crash (#187).
- The toolchain build now checks its own libraries for that fault with
  `toolchain/check_load_delay.py` of the platform, which also checks any program.

## [4.9.2] - 2026-12-24

_Component versions unchanged; the Lexra patches of GCC and musl change._

### Toolchain recipe of rtl8196e-linux v1.5.0 (fingerprint `31e6f406` → `47102b79`)

`platform.pin` moves to rtl8196e-linux v1.5.0. Every toolchain built from the previous
recipe is refused until rebuilt (`LEXRA_REBUILD=1`), and every program must be linked
again. The details are in the platform's `CHANGELOG.md`; what changes for the programs:

- `pthread_cancel()` of a thread blocked in a system call no longer crashes.
- In a static program built without PIC, `sigsetjmp()`, `dlsym()` and a failing `pipe()`
  no longer crash: the linker now goes through a stub that sets `$25`.
- The atomics of musl and GCC no longer execute `sync`, which the RLX4181 does not have
  and the kernel emulates at about 1.2 µs each.

Known limit: the bootloader's check that no sysroot header is used fails when GCC runs from
the directory it was built in, because it then searches the sysroot before its own headers.
A toolchain copied or renamed after its build passes. The previous recipe behaves alike.

## [4.9.0] - 2026-12-17

_crosstool-NG 1.28.0 → 1.29.0; binutils 2.45.1, GCC 15.2.0, musl 1.2.6 and Linux
headers 6.16 unchanged, from the same archives and patches._

### The Lexra toolchain recipe now lives in rtl8196e-linux only

The recipe — crosstool-NG pin and config, source digests, Alpine and Lexra patches,
`build_toolchain.sh`, `recipe_fingerprint.sh`, `TOOLCHAIN_UPDATE.md` — was carried
in two identical copies, `10-lexra-toolchain/` here and `toolchain/` in the platform
repository rtl8196e-linux, which builds the kernel. `10-lexra-toolchain/` is removed;
the gateway takes the recipe from the platform at the commit in `platform.pin`, so one
recipe builds the kernel and the rest of the firmware alike, and a toolchain change is
a platform release followed by a pin bump here. The recipe and its fingerprint are
unchanged (`31e6f406`): an installed toolchain stays valid.

- `lib/platform.sh` locates the platform for every script: `PLATFORM_SRC` if set
  (held to the pinned commit unless `PLATFORM_UNPINNED=1`), otherwise the pinned commit
  fetched into `.platform/rtl8196e-linux`, which the kernel wrapper already did.
- `build_toolchain.sh` (new, in this directory) builds the toolchain from it;
  `install_deps.sh` does the same.
- The Dockerfile copies the recipe from a named build context, `lexra-recipe`, set by
  the new `build_docker_image.sh`. A plain `docker build .` no longer works.
- crosstool-NG itself is installed by the recipe's `install_crosstool_ng.sh`
  (platform v1.1.0): the pinned release, tarball checked against
  `crosstool-ng.sha256`, built without root into `x-tools/crosstool-ng-<version>/`,
  where the recipe's `build_toolchain.sh` looks first. `install_deps.sh`, the
  Dockerfile and `build_toolchain.sh` here call it instead of each carrying its own
  download, check and build. The native installer used to put crosstool-NG in
  `/tmp/crosstool-ng-install`, gone after a reboot.
- `install_deps.sh` and the Dockerfile name `autoconf` and `automake`, which the
  toolchain build needs and which were only pulled in indirectly before.
- `lib/lexra_toolchain.sh` checks the installed toolchain against the platform's
  recipe. The kernel wrapper no longer runs a second check of its own: the platform's
  build checks against the same recipe.
- `lib/lexra_toolchain.sh` and `lib/platform.sh` are POSIX sh. Most of their callers
  (BusyBox, Dropbear and every userdata program) run under `/bin/sh`, where the
  bash-only `${BASH_SOURCE[0]}` the check used was a fatal "Bad substitution": since
  the check was introduced, those builds failed before compiling anything. The root
  now comes from `PROJECT_ROOT`, which every caller sources the library from.
- README and agent notes corrected: the Docker entrypoint links the Lexra toolchain
  and the Realtek tools into `/workspace`, not the Silabs tools (those are on the
  container's `PATH`); the Gecko SDK is 4.5.1; the i386 libraries serve Commander's
  32-bit helper only, the Lexra toolchain and the Realtek tools being x86-64.

### crosstool-NG 1.29.0, pinned and checked

The crosstool-NG release is now part of the recipe: `10-lexra-toolchain/crosstool-ng.version`
names it, `crosstool-ng.sha256` holds the digest of its tarball, and `install_deps.sh`, the
`Dockerfile` and `build_toolchain.sh` all follow them. Before, the native installer and the
Docker image fetched 1.28.0 over plain HTTP without any check, while the shipped
`x-tools` had been built with a 1.28.0 git snapshot (`1.28.0.3_a3fef85`).

The move does not change generated code. The Lidl 6.18.66 kernel built with both
toolchains has the same instructions at the same addresses and the same section sizes
(`.comment` aside); the 3337 instructions that differ keep their opcode and registers
and differ only by the displacement to data that moved by 16, 20 or 32 bytes, because
the kernel banner names the compiler and the new name is shorter.

### Three Alpine musl fixes, and every patch applies with no offset

musl takes the three Alpine patches added since the 2026-09-03 review, which
Alpine ships in musl 1.2.6-r7 and whose files match its APKBUILD digests:

- `006-alpine-0001-fix-toctou-race-in-popen-children-s-closing-of-other.patch`, the
  upstream fix for the `popen` race the 2026-09-03 review deferred to this rebuild;
- `007-alpine-fstatat-null.patch`: `fstatat()` accepts a NULL path with
  `AT_EMPTY_PATH`, as Linux does since 6.11;
- `008-alpine-CVE-2026-107891.patch`, the upstream fix for integer overflows in
  `regcomp()`, the regular-expression compiler BusyBox's `grep`, `sed` and `awk` use.

Alpine's `adjust-paths.patch` is not taken: it removes `_PATH_UTMP` / `_PATH_WTMP`
from `<paths.h>` for Alpine's utmps, a policy this firmware does not follow. The
binutils (`s390x-pie`) and GCC patches Alpine carries and we do not are still other
architectures and runtimes outside the v3.0.0 filter.

Every patch now applies to its tree, at its place in the stack, with no offset and no
fuzz. Five did not: binutils `001` and `002` (since the v3.0.0 rebase), musl `001` and
`003`, and the new musl `008`. Their bodies are regenerated against the exact tree they
apply to, their headers kept; for binutils and musl the tree the regenerated stack gives
is byte-identical to the one the original stack gives, so only the three new musl
patches change what is compiled.

### Every source archive is verified before use

crosstool-NG has digests only for the versions in its own tables, so binutils 2.45.1,
GCC 15.2.0 and the 6.16 headers were downloaded unchecked ("digest missing").
`build_toolchain.sh` now downloads first, checks those archives against
`10-lexra-toolchain/sources.sha512` — Alpine's SHA-512 for binutils, GCC and musl, the
archive matching kernel.org's published digest for the headers — and fails on any
archive that neither crosstool-NG nor that file can verify. It then builds with downloads
forbidden, from the checked copies only. musl is fetched from Alpine's distfiles mirror
first (musl-libc.org was unreachable during the 2026-12-15 test).

### The installed toolchain records its recipe, and every build checks it

`build_toolchain.sh` and the Docker image write a fingerprint of the recipe —
crosstool-NG pin, config, source digests, patches — into
`x-tools/mips-lexra-linux-musl/.recipe-fingerprint`. Every script that compiles for the
RTL8196E (bootloader, kernel, BusyBox, Dropbear, the userdata programs) compares it with
the recipe of the tree it builds, through `lib/lexra_toolchain.sh`: a toolchain built
from another recipe — a patch changed with the same GCC version, for instance — is
refused; one built before this change only gets a warning, or an error with
`LEXRA_TOOLCHAIN_STRICT=1`. `build_toolchain.sh` no longer skips merely because the prefix
exists: it reuses a matching toolchain, and rebuilds a different one with
`LEXRA_REBUILD=1`, moving the old prefix aside.

The recipe's patches are read in place (`CT_LOCAL_PATCH_DIR`) instead of being copied
into `~/.crosstool-ng/patches`, where files left by an older recipe were applied too.
The Docker image now builds the toolchain with `build_toolchain.sh`, the same path as a
native install.

---

## [4.8.0] - 2026-11-09

_Toolchain unchanged (crosstool-NG 1.28.0, binutils 2.45.1, GCC 15.2.0, musl 1.2.6, Linux
headers 6.16)._

### Gecko SDK 4.5.0 → 4.5.1

`install_silabs.sh` and the `Dockerfile` now fetch Gecko SDK 4.5.1 (EmberZNet
7.5.2), the latest release for Series 1. The firmware side of the change is in
`2-Zigbee-Radio-Silabs-EFR32/CHANGELOG.md`. An existing `silabs-tools/gecko_sdk/` is
not replaced by a rerun of the installer: move it aside first.

### Silicon Labs tools can be supplied by hand when silabs.com refuses the download

Since 2026-10-22 silabs.com answers `403 Forbidden` to `wget` and `curl` while a
web browser still gets the files, so the native installer and the Docker build
both stopped at `slc-cli`. Download `slc_cli_linux.zip` and
`SimplicityCommander-Linux.zip` in a browser, save them in
`12-silabs-toolchain/downloads/`, and run the same command again: both paths use a
file found there instead of downloading it. When neither works, the error now
names the file, the link to open, and where to save it, instead of a bare
"Failed to download". The Docker build reads the folder through a build-time
mount, so the archives are not copied into an image layer; they are not tracked
by git either. Nothing changes when the download succeeds.

---

## [4.3.0] - 2026-09-03

_Toolchain unchanged (crosstool-NG 1.28.0, binutils 2.45.1, GCC 15.2.0, musl 1.2.6, Linux
headers 6.16). Documentation only._

### Upstream review recorded, and the architecture constraint corrected

The 2026-09-03 Alpine review is logged in the table at the top of this file: no upstream
version moved in the four and a half months since the v3.0.0 rebase, and the only
substantive item in the whole delta is a musl backport for a TOCTOU race in `popen`, on a
code path no shipped binary uses.

`README.md` now says what actually pins the EFR32 half to x86_64, which is narrower than
the previous wording implied. Silicon Labs publishes macOS archives for both Commander and
`slc-cli`, and `SimplicityCommander-Linux.zip` — the archive `install_silabs.sh` already
downloads — carries `aarch64` and `aarch32` builds beside the x86_64 one. The single real
blocker on an arm64 host is `slc-cli`, which bundles its own x86_64 CPython. Two local
consequences are documented rather than fixed, for want of an arm64 machine to test on:
`install_silabs.sh` extracts Commander by a name hardcoded to `x86_64`, and its
architecture guard accepts `aarch64` for an install that cannot finish.

---

## [4.0.0] - 2026-08-10

_Toolchain unchanged since 3.0.0 (crosstool-NG 1.28.0, binutils 2.45.1, GCC
15.2.0, musl 1.2.6, Linux headers 6.16). One host dependency drops out._

### `xxd` dropped from the host dependencies (issue #147)

`install_deps.sh` and the `Dockerfile` no longer install `xxd`. Its only consumers were
`build_fullflash.sh` and `create_fullflash.sh`, which read the partition magic bytes back
out of the assembled image; both now use `od` (coreutils) instead, so nothing in the tree
invokes `xxd` any more. Reported by @hlyi, who hit the flip side of this on a fresh Debian
host: `xxd` is not installed by default there, and the flash scripts died on it. Details
in the RTL8196E changelog.

---

## [3.0.0] - 2026-04-16

### Toolchain — Alpine edge rebase (binutils 2.45.1, GCC 15.2.0, musl 1.2.6)

The toolchain has been rebased onto **Alpine Linux edge** for the three
generic components. The move jumps GCC across seven major releases
(8 → 15) and carries roughly eleven years of upstream work, including the
C++17/20/23 frontends, all current security hardening defaults, and Modern
MIPS codegen fixes that were never backported to GCC 8.

#### Why Alpine, not stock upstream

Two concrete reasons:

1. **musl is a first-class citizen in Alpine.** Every patch shipped by
   Alpine for GCC, binutils, and musl has been tested end-to-end on a
   musl-based system. Stock upstream patches often assume glibc and leak
   glibc-only idioms into the build (e.g. `libssp_nonshared.a`, fortify
   headers paths, static PIE relocations). Alpine has already done the
   work to make these components behave correctly on musl — reusing their
   patch set eliminates a whole class of subtle runtime bugs that don't
   surface until `ld-musl.so` actually loads a binary.

2. **Security hardening is on-by-default.** Alpine's GCC patch set turns
   on `-D_FORTIFY_SOURCE=2`, `-Wl,-z,now`, `-Wformat -Wformat-security`,
   `-Wtrampolines`, and static-PIE support **out of the box**. These are
   the same defaults Alpine ships to production, curated by a team that
   runs them under attack every day. Replicating them from stock GCC
   would require porting ~15 patches individually; inheriting Alpine's
   tree gives them for free, with the same review trail.

The Lexra / RTL8196E delta stays a **small local patch** on top of the
Alpine-patched source, so upstream security fixes can be pulled in by
bumping Alpine without re-auditing the local patches.

#### Component details

| Component | v2.x → v3.0 | Notes |
|-----------|-------------|-------|
| binutils | 2.34 → **2.45.1** | +11 years of MIPS/ELF work. 2 Alpine patches + 1 local (81 lines). |
| GCC | 8.5.0 → **15.2.0** | +7 major releases. 24 Alpine patches + 1 local (198 lines). |
| musl | 1.2.5 → **1.2.6** | Minor bump. 5 Alpine patches (incl. 2 CVE fixes) + 1 local (324 lines). |
| Linux headers | 5.10.240 → **6.16** | Aligns with the production kernel 6.18 on the gateway. |
| crosstool-NG | 1.26.0 → **1.28.0** | First ct-ng version to support GCC 15.x. |

#### Patch stack reorganisation

- **`CT_PATCH_ORDER="local"`** — crosstool-NG's bundled patches are now
  bypassed entirely. The patch stack is strictly Alpine → local Lexra,
  which removes an entire reconciliation axis (no more "does the ct-ng
  bundled patch conflict with the Alpine patch?" decisions on every
  version bump).
- **Alpine patches imported verbatim**, numbered `001-alpine-*` through
  `024-alpine-*`. Gateway-specific filters applied: arch-specific
  (aarch64/s390x/ppc/x86_64/riscv/loongarch) and language-specific
  (Ada/D/Go/phobos) patches were dropped since we're MIPS-only, C-only.
- **Local Lexra patches renumbered** to `600-Lexra.patch` (binutils),
  `970-Lexra.patch` (GCC), `900-Lexra.patch` (musl). All three were
  regenerated from scratch against the Alpine-patched source via
  `diff -urN`, replacing the fragile manually-edited hunks that had
  drifted across seven major GCC releases.

#### Lexra support preserved

The local patches retain everything that makes the Lexra LX4380 work:

- **binutils**: `bfd_mach_mips_lx4380/5280/5380` machine numbers,
  `PROCESSOR_LX*` entries in `bfd/cpu-mips.c`, `gas/config/tc-mips.c`,
  and `include/opcode/mips.h`.
- **GCC**: `-march=lx4380/lx5280/lx5380` recognition, `TARGET_LEXRA` /
  `TARGET_LX*` macros, `__mlexra` / `__mlx4380` / `__mlx5380` builtin
  defines (consumed by musl's atomics and pthread_arch), `TUNE_MIPS3000`
  scheduling for the R3000-like core, `ISA_HAS_SYNC` / `ISA_HAS_LL_SC`
  for LX5380, `ISA_HAS_CONDMOVE` extension, soft-float defaulting for
  `march=lx*`, disabled `lwl/lwr/swl/swr` patterns for LX5280 (which
  lacks these instructions), `flag_fix_bdsl` / `-mno-bdsl` option for
  branch delay slot correctness, `can_delay` attribute adjusted to
  honour `flag_fix_bdsl`.
- **musl**: atomic operation workarounds for LX4380/LX5380, LX4380
  branch-delay-slot NOP padding in assembly, LX5380 `mflxc0`-based thread
  pointer access, VDSO disabled for LX4380, `.note.GNU-stack` markers
  added to all MIPS assembly files (required by newer linkers).

#### x-tools minimisation

The final toolchain payload has been aggressively trimmed. Each component
was kept only if it has a real consumer in the repo's build graph.

**Debug facilities — all dropped:**

| Component | Why dropped |
|-----------|-------------|
| GDB (`CT_DEBUG_GDB=n`) | Gateway debugging uses serial console, ssh, and target-side `strace`. No use for a cross-GDB. |
| DUMA (`CT_DEBUG_DUMA=n`) | Debug malloc allocator. Not used by any build in the repo. |
| strace (`CT_DEBUG_STRACE=n`) | If needed on-target, BusyBox can be rebuilt with its own strace applet — no need to ship a separate binary from the toolchain. |
| ltrace (`CT_DEBUG_LTRACE=n`) | Already off; kept off. |

**Companion libraries — unused ones dropped:**

| Component | Why dropped |
|-----------|-------------|
| expat (`CT_COMP_LIBS_EXPAT=n`) | Was only a GDB dependency. GDB is gone. |
| gettext (`CT_COMP_LIBS_GETTEXT=n`) | NLS is disabled (`CT_TOOLCHAIN_ENABLE_NLS=n`). Nothing consumes it. |
| ncurses (`CT_COMP_LIBS_NCURSES=n`) | Was only a GDB dependency. The gateway's `nano` userspace app builds its **own** ncursesw-6.6 via `34-Userdata/nano/build_ncursesw.sh`, independent of the toolchain. |

**Companion libraries — kept:**

| Component | Why kept |
|-----------|----------|
| gmp, mpfr, mpc, isl | Direct GCC build dependencies (arbitrary-precision math). |
| zlib, zstd | GCC LTO and binutils debug-compression support. |
| libiconv | Used by GCC for source-code encoding conversion and by binutils BFD for ELF string translation. On a glibc host it could fall back to system iconv, but keeping libiconv in the toolchain makes the cross-compiler more portable. |

**Language frontends — C/C++ only:**

| Frontend | Status |
|----------|--------|
| C | Always on. |
| C++ | Kept on (`CT_CC_LANG_CXX=y`). `zigbeed`, `otbr-agent`, and other target userspace apps need it. |
| Fortran, Ada, D, Objective-C, Go | Off. |

### Environment — crosstool-NG 1.28.0

- **Dockerfile** and **install_deps.sh** both updated to install
  crosstool-NG 1.28.0 (up from 1.26.0). 1.28.0 is the first ct-ng
  release with a GCC 15.x option.
- Build orchestration otherwise unchanged — same two entry points
  (native via `install_deps.sh`, Docker via `Dockerfile`), same
  `x-tools/mips-lexra-linux-musl/` output layout, same auto-detection
  from downstream build scripts.

### Documentation

- `CLAUDE.md` and `README.md` version tables refreshed to reflect the
  new toolchain components.
- `CLAUDE.md` now documents that kernel headers in ct-ng are pinned to
  6.16 (the latest in ct-ng 1.28.0), while the gateway itself runs
  Linux 6.18 — the ABI gap is immaterial for cross-compilation.
- `TOOLCHAIN_UPDATE.md`, the specification that drove the Alpine rebase,
  now lives in `10-lexra-toolchain/` next to the patches, configuration
  and build script it governs.

---

## [2.x series] — 2026 Q1 to Q2

No changes to the toolchain across the entire v2 line. The Silabs-tools
installer (`12-silabs-toolchain/`) and Realtek-tools builder
(`11-realtek-tools/`) evolved in lockstep with the EFR32 and RTL8196E
chapters, but the Lexra MIPS cross-toolchain was frozen on:

- crosstool-NG 1.26.0
- binutils 2.34
- GCC 8.5.0
- musl 1.2.5
- Linux headers 5.10.240

See the top-level repository `CHANGELOG.md` entries for the individual
v2.0, v2.0.1, v2.1.0 … v2.1.6 releases.

---

## [1.0.0] — First release

Introduced the Lexra MIPS cross-toolchain into the repository. Before
v1.0.0 (tagged as `v0`), the repo was teardown and documentation only —
no build environment, no toolchain.

Baseline toolchain components established at v1.0.0:

- **crosstool-NG 1.26.0** as the build orchestrator.
- **binutils 2.34** with a single local Lexra patch (`600-Lexra.patch`)
  adding `lx4380/lx5280/lx5380` CPU recognition and the Lexra-specific
  opcodes (`madh`, `madl`, `mazh`, `mazl`, `sllv2`, ...).
- **GCC 8.5.0** with a local Lexra patch (`970-Lexra.patch`) covering
  `-march=lx*`, `TARGET_LEXRA`, branch-delay-slot handling, and disabled
  unaligned load/store patterns for LX5280.
- **musl 1.2.5** with a local Lexra patch (`910-lexra.patch`) providing
  atomic, crt, pthread_arch, and assembly workarounds for the LX4380/5380.
- **Linux 5.10.240** kernel headers, tracking the production kernel line.

Environment entry points:
- `install_deps.sh` — native Ubuntu / WSL2 path.
- `Dockerfile` — reproducible Ubuntu 22.04 image.
- Both landed on the same `x-tools/mips-lexra-linux-musl/` layout so
  downstream scripts would not need to care which path was taken.
