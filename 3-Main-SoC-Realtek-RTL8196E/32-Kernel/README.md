# Linux Kernel for RTL8196E (6.18 + 7.3)

This directory builds the Linux kernel of the gateway firmware.

The kernel port itself — the Lexra architecture patches, the from-scratch drivers, the
board devicetrees, the toolchain recipe — lives in its own repository,
[rtl8196e-linux](https://github.com/jnilo1/rtl8196e-linux), shared with other RTL8196E firmwares. The file
[`platform.pin`](https://github.com/jnilo1/rtl8196e-gateway/blob/main/platform.pin) at the root of this repository names the revision
this firmware builds from. What stays here belongs to the gateway: its kernel
configuration, its I-MEM placement, its image format, its benches and its pre-built
images.

**Two kernel lines** are shipped and selectable with the `KERNEL` environment variable
(default `6.18`):

| `KERNEL` | Version | Configuration |
|----------|---------|---------------|
| `6.18` *(default)* | [Linux 6.18.68](https://cdn.kernel.org/pub/linux/kernel/v6.x/) — stable 6.18.x LTS family | `config-6.18-realtek.txt` |
| `7.3` | [Linux 7.3.9](https://cdn.kernel.org/pub/linux/kernel/v7.x/) | `config-7.3-realtek.txt` |

The two lines coexist, each with its own configuration and its own pre-built images. A
Lidl user who sets nothing builds and flashes the `6.18` line.

## Why Linux 6.18?

Linux 6.18 is an **[LTS](https://www.kernel.org/category/releases.html)** release, maintained upstream for several years. It brings a modern kernel surface to the gateway while remaining practical to cross-compile against the project's Lexra MIPS toolchain. Compared to legacy 3.10 / 4.14 / 5.10 lines, 6.18 gives us current driver APIs, recent security hardening defaults, and the in-kernel UART↔TCP bridge (`rtl8196e-uart-bridge`) used for the Zigbee radio path.

The point release of each line is pinned in the platform's [`kernel/lines.tsv`](https://github.com/jnilo1/rtl8196e-linux/blob/main/kernel/lines.tsv). The patches, overlay and config are keyed on the 6.18 family, not the point version, but a point bump is more than editing that table: the patches must still apply cleanly, and the I-MEM policy is keyed on the exact point release (`scripts/imem/policies/<KERNEL_VERSION>.tsv`, likewise any text layout under `scripts/imem/layouts/<KERNEL_VERSION>/`). When no policy file matches, the build leaves the I-MEM window empty (the platform places nothing there by itself), so a bump must carry over or re-select the policy — see [`scripts/imem/README.md`](scripts/imem/README.md).

## The Porting Challenge

Porting to modern Linux on the RTL8196E (Lexra RLX4181, MIPS-I class) was a **significant undertaking**:

| Challenge | Description |
|-----------|-------------|
| **Ethernet driver rewrite** | The Realtek SDK driver used obsolete APIs. It was completely rewritten to comply with modern kernel networking standards (NAPI, phylib, devicetree). |
| **Lexra CPU support** | The Lexra MIPS variant lacks `ll/sc` in hardware. Required kernel-side emulation (`simulate_llsc`) plus atomics/memory-barrier patches. |
| **Platform code cleanup** | Realtek SDK platform code was heavily tied to old kernel internals. Board support was rewritten around modern devicetree and platform drivers. |
| **Build system changes** | Successive Kbuild generations moved enough code around that the overlay/patch set had to be regenerated against 6.x. |

The result is a clean, maintainable kernel that can be updated to newer 6.18.x point releases with minimal friction. What carries over to a new kernel line, and how to debug a port, is the platform's [porting guide](https://github.com/jnilo1/rtl8196e-linux/blob/main/docs/PORTING.md).

## Contents

| Directory/File | Description |
|----------------|-------------|
| [`config-6.18-realtek.txt`](https://github.com/jnilo1/rtl8196e-gateway/blob/main/3-Main-SoC-Realtek-RTL8196E/32-Kernel/config-6.18-realtek.txt) · `config-7.3-realtek.txt` | Kernel configuration (one per kernel line) |
| `kernel-img/<board>/kernel-<line>.img` | Pre-built flashable images, one per (board, kernel) pair |
| [`build_kernel.sh`](https://github.com/jnilo1/rtl8196e-gateway/blob/main/3-Main-SoC-Realtek-RTL8196E/32-Kernel/build_kernel.sh) | Build script: runs the platform's build with this firmware's settings |
| [`scripts/imem/`](scripts/imem/README.md) | I-MEM policies and text layouts of the shipped point releases, and the campaign that selects them |
| `deps/<version>.txt`, `scripts/watch/` | Kernel watch: the source files the production 6.18 build compiles (`kernel_deps.py`, regenerated at each bump), crossed weekly with the kernel CVEs fixed since the pinned release (`kernel_watch.py`, run by `.github/workflows/kernel-watch.yml`; one issue, label `kernel-watch`) |
| [`PERFORMANCE.md`](PERFORMANCE.md) | Ethernet throughput, release by release |
| In [rtl8196e-linux](https://github.com/jnilo1/rtl8196e-linux): [`kernel/patches-<line>/`](https://github.com/jnilo1/rtl8196e-linux/tree/main/kernel/patches-6.18), [`kernel/files-<line>/`](https://github.com/jnilo1/rtl8196e-linux/tree/main/kernel/files-6.18) | Patches on vanilla Linux, and the new files added to the tree (Realtek platform support, custom drivers, devicetrees) |
| [`tools/`](tools/README.md) | Optional on-gateway kernel diagnostic tools |

## Building

The build fetches [rtl8196e-linux](https://github.com/jnilo1/rtl8196e-linux) at the
pinned revision by itself, into `.platform/` at the root of this repository (it needs
`git`; later builds reuse it). It also works from a release archive without `.git`.
`PLATFORM_URL` fetches from somewhere else (a mirror, a local clone). To build from a
checkout of your own instead:

```bash
export PLATFORM_SRC=~/rtl8196e-linux
```

The build refuses a checkout at another revision than the pinned one, or with
uncommitted changes (`PLATFORM_UNPINNED=1` lets a developer build one anyway; such an
image is not a release image).

```bash
./build_kernel.sh [clean|menuconfig|olddefconfig|vmlinux]   # 6.18 / lidl (defaults)
KERNEL=7.3 ./build_kernel.sh                                # build the 7.3 line
BOARD=sengled-e39-g8c ./build_kernel.sh                     # build for the Sengled G4
```

### Options

| Option | Description |
|--------|-------------|
| *(none)* | Normal build: download sources if needed, apply patches, compile, package |
| `clean` | Remove kernel source directory and rebuild from scratch |
| `menuconfig` | Run kernel menuconfig interactively |
| `olddefconfig` | Update `.config` non-interactively against the current Kconfig |
| `vmlinux` | Build `vmlinux` only (skip packaging) |

### Board and kernel selection

Two environment variables pick what `build_kernel.sh` produces; both default to
the Lidl 6.18 build, and the output lands in `kernel-img/<board>/kernel-<line>.img`:

| Variable | Default | Values |
|----------|---------|--------|
| `BOARD`  | `lidl`  | `lidl`, `sengled-e39-g8c` (Sengled Smart Hub G4) |
| `KERNEL` | `6.18`  | `6.18`, `7.3` |

```bash
./build_kernel.sh                                  # lidl / 6.18  → kernel-img/lidl/kernel-6.18.img
KERNEL=7.3 ./build_kernel.sh                       # lidl / 7.3
BOARD=sengled-e39-g8c ./build_kernel.sh            # G4 / 6.18
BOARD=sengled-e39-g8c KERNEL=7.3 ./build_kernel.sh # G4 / 7.3
```

`BOARD` selects the device tree built into the image. Porting to another RTL8196E
board means adding an `rtl8196e-<board>.dts`, one Kconfig entry and one Makefile
line in the platform — the recipe is documented in its
`kernel/files-<line>/arch/mips/boot/dts/realtek/Makefile` and in the devicetree Kconfig
choice (`kernel/files-<line>/arch/mips/realtek/Kconfig`).

### Build process

The script checks the platform checkout and the toolchain, then the platform's build will:
1. Download the pinned Linux source of the selected line (if not present)
2. Apply all patches from the platform's `kernel/patches-<line>/`, then the release's text layout pads when `scripts/imem/layouts/<KERNEL_VERSION>/` exists here (none exists for the pinned 6.18.68 and 7.3.9)
3. Overlay Realtek platform files from the platform's `kernel/files-<line>/`
4. Compile the kernel with this directory's `config-<line>-realtek.txt`
5. Apply the exact point release's versioned I-MEM policy, when present
6. Verify its local holes, SRAM budget and runtime-patching safety
7. Package the compressed kernel image (zboot) into `kernel-img/<board>/kernel-<line>.img`, ready to flash

The shipped 6.18.68 and 7.3.9 policies live under `scripts/imem/policies/`.
`IMEM_POLICY_DISABLE=1` is an experimental escape hatch and requires a clean build tree;
normal production builds always apply and verify the matching policy. Without a policy
file for the exact point release, the I-MEM window stays empty: the platform places
nothing there by itself. The selection procedure, and the split between this firmware
and the platform, are documented in [`scripts/imem/README.md`](scripts/imem/README.md).

**Requirements**: [Toolchain](../../1-Build-Environment/README.md) must be built first,
from the platform's recipe (`1-Build-Environment/build_toolchain.sh`); the build checks
its fingerprint.

## Output

- `kernel-img/<board>/kernel-<line>.img` — Flashable kernel image with Realtek
  header (~1.4 MB). The four shipped pre-built images are
  `kernel-img/{lidl,sengled-e39-g8c}/kernel-{6.18,7.3}.img`.

## Technical Details

### Build process (zboot)

The kernel uses the in-tree `arch/mips/boot/compressed/` (zboot) decompressor — no external LZMA tool or loader is needed.

1. Compile kernel → `vmlinux`
2. zboot compresses the kernel with LZMA and prepends a small decompressor → `vmlinuz` (ELF)
3. Strip to raw binary → `vmlinuz.bin`
4. Add Realtek header (cvimg) → `kernel-img/<board>/kernel-<line>.img`

### Key patches

- Lexra MIPS support (kernel-side `ll/sc`/`sync` emulation, atomics, memory barriers)
- RTL8196E SoC and board support (devicetree, platform drivers)
- SPI flash driver, GPIO bank, LEDs (gpio-leds + PWM brightness modes)
- From-scratch Ethernet driver (`rtl8196e-eth`) targeting modern APIs
- In-kernel UART↔TCP bridge (`rtl8196e-uart-bridge`) for the Zigbee radio path
- 8250-compatible UART (`8250_rtl819x`), hardware timer clocksource (`timer-rtl819x`)

## 🙏 Credits

The kernel platform support traces back to early work by [Gaspare Bruno](https://github.com/ggbruno) on the Realtek target:
- [ggbruno/openwrt — Realtek branch](https://github.com/ggbruno/openwrt/tree/Realtek/target/linux/realtek)

Those patches (originally for Linux 4.14) were heavily reworked for 5.10, then regenerated against 6.18 as part of the v3.0 rebase. They are now maintained in rtl8196e-linux, which imported them from release v4.8.2.

## 🔗 References

- [rtl8196e-linux](https://github.com/jnilo1/rtl8196e-linux) — the kernel port this firmware builds from
- [Linux 6.18 and 7.3](https://kernel.org/)
- [I-MEM selection and text layout tools](scripts/imem/README.md)
- [Lexra processors](https://en.wikipedia.org/wiki/Lexra)
