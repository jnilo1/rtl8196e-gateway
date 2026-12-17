# 1-Build-Environment — Toolchains & Reproducible Build

Unified setup that brings up every toolchain the rest of the repo depends on. Works in two
equivalent modes: **native Ubuntu/WSL2** via `install_deps.sh`, or **Docker** via
`Dockerfile`. Both install to the same layout so downstream build scripts don't know (or
care) which mode was used.

## What gets installed

| Tool | Used by | Source | Install path (relative to project root) |
|---|---|---|---|
| **Lexra MIPS toolchain** (gcc 15.2.0, binutils 2.45.1, musl 1.2.6) | RTL8196E bootloader, kernel, rootfs, userdata | Built from source via crosstool-NG 1.29.0 + Alpine edge and Lexra patches, from the recipe in rtl8196e-linux (`toolchain/`); the recipe's `install_crosstool_ng.sh` installs crosstool-NG itself | `x-tools/mips-lexra-linux-musl/`, crosstool-NG in `x-tools/crosstool-ng-1.29.0/` |
| **Realtek tools** (`cvimg`, `lzma`, MIPS `flash_erase`) | Image packaging, flash erase | Built from source | `1-Build-Environment/11-realtek-tools/bin/` |
| **ARM GCC 12.2** (Cortex-M) | EFR32 firmware builds | Prebuilt tarball from ARM | `silabs-tools/arm-gnu-toolchain/` |
| **slc-cli 5.11** + **Gecko SDK 4.5.1** | EFR32 project generation / build | Zip download + git-lfs clone | `silabs-tools/slc_cli/`, `silabs-tools/gecko_sdk/` |
| **Simplicity Commander** | EFR32 flashing, fw inspection | Prebuilt binary | `silabs-tools/commander/` |

Only the Lexra toolchain and Realtek tools are built from source — the rest are downloaded
prebuilt. Full setup takes ~45 min; ~4 GB native, ~8 GB as a Docker image.

## Layout of this directory

```
1-Build-Environment/
├── README.md                   user-facing setup guide
├── Dockerfile                  Ubuntu 22.04 based reproducible image
├── build_docker_image.sh       builds it, passing the platform's toolchain recipe in
├── install_deps.sh             native orchestrator (apt + sub-scripts)
├── build_toolchain.sh          installs the pinned crosstool-NG, builds the Lexra toolchain from the platform's recipe
├── 11-realtek-tools/
│   ├── build_tools.sh          builds cvimg, lzma, flash_erase (downloads mtd-utils 2.2.0 on the fly)
│   ├── cvimg/                  Realtek 16-byte header image tool (source)
│   ├── lzma-4.65/              legacy LZMA utility (source)
│   └── lzma-loader/            kernel LZMA decompressor stub (built by kernel tree, not here)
└── 12-silabs-toolchain/
    ├── install_silabs.sh       downloads slc-cli, gecko_sdk, arm-gnu, commander
    └── downloads/              hand-downloaded slc-cli / Commander zips (gitignored)
```

## Two entry points, same result

### Native

```bash
cd 1-Build-Environment
sudo ./install_deps.sh
```

- Installs apt packages (build-essential, bison/flex/bc, libssl/libelf, squashfs-tools,
  mtd-utils, fakeroot, 32-bit libs for legacy binaries, Java 21 for slc-cli, cmake, tftp,
  git-lfs, python3, …).
- Enables the `i386` architecture (Commander's helper `cct_linux` is 32-bit x86).
- Runs the platform recipe's `install_crosstool_ng.sh` and `build_toolchain.sh`, then
  `11-*/build_tools.sh` and `12-*/install_silabs.sh`, as the invoking user via
  `sudo -u "$REAL_USER"`, so the resulting trees are owned correctly.
- Requires sudo; otherwise self-contained.

### Docker

```bash
cd 1-Build-Environment
./build_docker_image.sh          # docker build with the platform's recipe as context
docker run -it --rm -v "$(pwd)/..:/workspace" rtl8196e-gateway-builder
# or, one-shot:
docker run --rm -v "$(pwd)/..:/workspace" rtl8196e-gateway-builder \
    /workspace/3-Main-SoC-Realtek-RTL8196E/build_rtl8196e.sh
```

- Base: `ubuntu:22.04`, non-root `builder` with passwordless sudo.
- Toolchains are built inside `/home/builder/` during `docker build`. The entrypoint
  symlinks them back to `/workspace/x-tools` and `/workspace/1-Build-Environment/11-realtek-tools/bin`
  so the in-container layout matches the native layout downstream scripts expect.
- crosstool-NG is installed by the recipe's `install_crosstool_ng.sh` and the toolchain
  built by its `build_toolchain.sh`, the same scripts as the native path
  (`PROJECT_ROOT=/home/builder`). The recipe reaches the image as the named
  build context `lexra-recipe`, which `build_docker_image.sh` sets: a plain
  `docker build .` fails on the `COPY --from=lexra-recipe` lines. Its download pass is retried 3 times because
  mirrors are flaky; the build pass itself runs offline.

## Where the Lexra toolchain recipe lives

The recipe — crosstool-NG pin and config, source digests, Alpine and Lexra patches,
`build_toolchain.sh`, `recipe_fingerprint.sh`, `TOOLCHAIN_UPDATE.md` — is `toolchain/` in
the platform repository rtl8196e-linux, at the commit in `../platform.pin`. It is not
copied here. `../lib/platform.sh` locates it: `PLATFORM_SRC` if set (held to the pin
unless `PLATFORM_UNPINNED=1`), otherwise the pinned commit fetched into `../.platform/`
(git and network on first use, reused afterwards). `build_toolchain.sh`,
`install_deps.sh`, `build_docker_image.sh` and `lib/lexra_toolchain.sh` all go through
it. A recipe change is made in the platform, under its rules, and reaches the gateway
with a `platform.pin` bump.

## How downstream scripts find the toolchains

Build scripts throughout the tree auto-detect. They do not hard-code absolute paths:

- `3-Main-SoC-Realtek-RTL8196E/build_rtl8196e.sh` adds
  `${PROJECT_ROOT}/x-tools/mips-lexra-linux-musl/bin` to `PATH` if
  `mips-lexra-linux-musl-gcc` is not already on it.
- Every script that compiles for the RTL8196E (bootloader, kernel, rootfs, userdata) then
  sources `lib/lexra_toolchain.sh` and calls `lexra_toolchain_check`: the
  `.recipe-fingerprint` of the prefix that PATH actually selects must match the pinned
  platform's `toolchain/`. A mismatch is an error; a prefix without a fingerprint (built
  before fingerprinting) is a warning, an error with `LEXRA_TOOLCHAIN_STRICT=1` — set it
  for release builds.
- `2-Zigbee-Radio-Silabs-EFR32/build_efr32.sh` detects `${PROJECT_ROOT}/silabs-tools/` and
  sources its `env.sh` to export `GECKO_SDK`, `ARM_GCC_DIR`, and
  `JAVA_TOOL_OPTIONS=-Duser.home=<silabs-tools>`.

That last `JAVA_TOOL_OPTIONS` hack is load-bearing: `slc-cli` is a Java app that resolves
`user.home` from `/etc/passwd` and would otherwise dump its SimplicityStudio workspace into
`/root` or the real home directory.

## Gotchas

- **Sudo is required for the native path** — `install_deps.sh` exits unless it runs as
  root, and runs the per-user steps as `$SUDO_USER` (`sudo -u "$REAL_USER"`). Start it with
  `sudo` from a normal account, not from a root shell: the user would then be root, and
  crosstool-NG refuses to build as root.
- **silabs.com refuses command-line downloads** (Akamai `403` since 2026-10-22; a
  browser still works). `install_silabs.sh` and the Dockerfile use
  `12-silabs-toolchain/downloads/slc_cli_linux.zip` / `SimplicityCommander-Linux.zip`
  when present (Docker reads them through a `RUN --mount=type=bind`, so they never
  land in a layer), otherwise try `wget` and stop with a "download it in a browser,
  drop it there" message. Do not mirror the archives or fake a browser User-Agent.
- **git-lfs is mandatory** — `gecko_sdk` won't clone correctly without it; both entry
  points install it explicitly.
- **i386 multiarch** — Commander's `cct_linux` helper is a 32-bit x86 binary; without
  `dpkg --add-architecture i386` + `libc6-i386` it fails with a cryptic "No such file".
  The Lexra toolchain and the Realtek tools are x86-64.
- **WSL2 vs Docker Desktop** — native WSL2 installs are noticeably faster than
  Docker-Desktop-on-Windows for this tree.
- **The Lexra toolchain is Lexra, not generic MIPS** — the RLX4181 has no `ll`/`sc`,
  and it has Lexra-specific instructions of its own. Do not substitute a stock
  `mips-linux-gnu-gcc`; the Lexra patches of the platform's recipe are required.
- **Editing the recipe follows the platform's rules** — Alpine edge as the source of
  truth, `crosstool-ng.config` edited by hand (never `ct-ng menuconfig`/`olddefconfig`),
  every patch at offset 0 with no fuzz: see the platform's `CLAUDE.md` and
  `toolchain/TOOLCHAIN_UPDATE.md`.
- **A recipe change invalidates every installed toolchain** — the fingerprint changes, so
  builds refuse the old prefix until `LEXRA_REBUILD=1 ./build_toolchain.sh`
  has rebuilt it (the old prefix is moved aside, not deleted).
- **`lzma-loader/`** lives under `11-realtek-tools/` but is *not* built by `build_tools.sh`
  — the RTL8196E kernel build pulls it in during its own image-packaging step.

## When to touch this directory

- Bumping a toolchain version (ARM gcc, Gecko SDK, slc-cli, Commander). The Lexra
  toolchain is bumped in the platform, then pinned here.
- Adding a new host package that a downstream build needs → add to both
  `install_deps.sh` *and* the `Dockerfile` so the two paths stay in sync. A package the
  toolchain or kernel build itself needs also goes into the platform README's "Host
  requirements" list.
- Fixing a crosstool-NG build regression → in the platform's `toolchain/`.
- Kernel headers in the ct-ng config are pinned to 6.16 (the userspace ABI headers of the
  toolchain, unrelated to the kernels the gateway runs: 6.18 by default, or 7.3).
- For **anything else** (kernel, rootfs, EFR32 firmware) work in `2-*/` or `3-*/`, not here.
