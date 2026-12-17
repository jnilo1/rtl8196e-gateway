# Build Environment

This environment is for developers who want to rebuild the RTL8196E Linux
system or EFR32 radio firmware from source.

> **Installing pre-built firmware does not require this toolchain.** Follow the
> [first-install guide](../docs/getting-started.md#3-prepare-the-computer) for
> the much smaller host-package set. The complete environment below takes about
> 45 minutes and several gigabytes.

## Choose a build method

| | Native Ubuntu / WSL2 | Docker |
| --- | --- | --- |
| Best for | Regular development, fastest I/O | Reproducible isolated setup |
| Host | Ubuntu 22.04 or Ubuntu 22.04 under WSL2 | Any **x86_64** Docker host (see below) |
| Setup time | About 45 minutes | About 45 minutes |
| Disk use | About 4 GB in the project | About 8 GB Docker image |
| Output ownership | Normal project user | Bind-mounted project files |

For Windows development, native Ubuntu 22.04 under WSL2 is normally faster and
simpler than Docker Desktop. For occasional or CI builds, Docker provides the
more reproducible boundary.

### Architecture: what actually pins the EFR32 half to x86_64

Silicon Labs publishes its tools for several platforms — Commander and `slc-cli`
both have macOS archives, and the Linux Commander download contains `aarch64`
and `aarch32` builds beside the x86_64 one. The constraint here is narrower than
"Silabs is x86-only", and worth stating precisely.

| Component | Linux x86_64 | Linux aarch64 | Note |
|---|---|---|---|
| ARM GCC 12.2 | yes | yes | `install_silabs.sh` already interpolates `uname -m` into the download URL |
| Simplicity Commander | yes | yes | `Commander_linux_aarch64_*.tar.bz` ships inside the same `SimplicityCommander-Linux.zip` we download |
| `slc-cli` | yes | **no** | it bundles its own CPython 3.10, built for x86_64 |
| Gecko SDK | — | — | source, architecture-neutral |

So on an arm64 Linux host `slc-cli` is the one real blocker for *building* EFR32
firmware. Two caveats sit next to it. `install_silabs.sh` extracts
`Commander_linux_x86_64_*` by name, so it would take the wrong build on arm64
even though the right one is in the archive it just downloaded. And its
architecture guard accepts `aarch64`, which lets that host start an install it
cannot finish.

Note also that Commander carries a **32-bit** x86 helper,
`commander/resources/cct_linux` — that is why `install_deps.sh` and the
`Dockerfile` enable the `i386` architecture, and why running the x86_64 build
under emulation on Apple Silicon does not help: Docker Desktop's x86 translation
does not cover 32-bit binaries.

The RTL8196E half carries no architecture constraint at all, because nothing
prebuilt for the host is shipped: the Lexra toolchain is built from source by
crosstool-NG and the Realtek image tools are compiled by the build scripts. An
arm64 Linux host therefore builds the complete gateway system — bootloader,
kernel, rootfs, userdata — and can flash the radio too, since `flash_efr32.sh`
drives a Python virtualenv (`universal-silabs-flasher`) rather than Commander,
and the EFR32 firmware images are committed pre-built under
`2-Zigbee-Radio-Silabs-EFR32/*/firmware/`.

For a macOS host, all of this runs in a Linux virtual machine, natively on an
Intel Mac. Silicon Labs' own macOS tools exist and can be used directly for
EFR32 work, but they are outside these build scripts, and they do not help with
the RTL8196E half: that one requires Linux whatever the architecture, because
the userdata image is built with `mkfs.jffs2`. Flashing a gateway from a VM
needs its network adapter in **bridged** mode; see the
[upgrade guide](../docs/upgrading.md#host-prerequisites).

## Native setup

```bash
git clone https://github.com/jnilo1/rtl8196e-gateway.git
cd rtl8196e-gateway/1-Build-Environment
sudo ./install_deps.sh
```

The script:

1. installs Ubuntu host packages and i386 compatibility libraries;
2. installs the crosstool-NG release the Lexra toolchain recipe pins, then
   builds the patched Lexra MIPS toolchain from that recipe in rtl8196e-linux
   (fetched at the pinned commit into `.platform/`, see below);
3. builds the Realtek image tools;
4. downloads ARM GCC, `slc-cli`, Gecko SDK 4.5.1, and Commander;
5. writes the tools under the project directory where build scripts discover
   them automatically.

Created directories:

```text
<project>/.platform/rtl8196e-linux/     (unless PLATFORM_SRC is set)
<project>/x-tools/crosstool-ng-1.29.0/
<project>/x-tools/mips-lexra-linux-musl/
<project>/silabs-tools/
<project>/1-Build-Environment/11-realtek-tools/bin/
```

The installer must be invoked with `sudo`; it runs per-user build steps as the
invoking user so the generated trees retain useful ownership.

## Docker setup

From `1-Build-Environment`:

```bash
./build_docker_image.sh
```

The script passes the Lexra toolchain recipe from `rtl8196e-linux` to
`docker build`. A plain `docker build .` fails, because it has no recipe to copy
from.

Open an interactive build shell:

```bash
docker run -it --rm \
  -v "$(pwd)/..:/workspace" \
  rtl8196e-gateway-builder
```

Or run a complete build directly:

```bash
# RTL8196E side
docker run --rm \
  -v "$(pwd)/..:/workspace" \
  rtl8196e-gateway-builder \
  /workspace/3-Main-SoC-Realtek-RTL8196E/build_rtl8196e.sh

# EFR32 side
docker run --rm \
  -v "$(pwd)/..:/workspace" \
  rtl8196e-gateway-builder \
  /workspace/2-Zigbee-Radio-Silabs-EFR32/build_efr32.sh
```

The bind mount is bidirectional, so built images appear in the normal project
directories. The container entrypoint links its Lexra toolchain and Realtek
tools to `/workspace/x-tools` and `/workspace/1-Build-Environment/11-realtek-tools/bin`,
the locations native build scripts expect; the Silabs tools are on the
container's `PATH`, with `GECKO_SDK` and `ARM_GCC_DIR` set.

If you still have the pre-v4 image name, retag it rather than rebuilding:

```bash
docker tag lidl-gateway-builder rtl8196e-gateway-builder
```

## What is installed

| Tool set | Used by | Version / source | Project location |
| --- | --- | --- | --- |
| Lexra MIPS GCC/binutils/musl | Bootloader, kernel, rootfs, userdata | GCC 15.2.0, binutils 2.45.1, musl 1.2.6 | `x-tools/mips-lexra-linux-musl/` |
| Realtek `cvimg`, `lzma`, `flash_erase` | Image packaging and device tools | Built from source | `1-Build-Environment/11-realtek-tools/bin/` |
| ARM GCC | EFR32 applications | 12.2 | `silabs-tools/arm-gnu-toolchain/` |
| Silabs `slc-cli` + Gecko SDK | EFR32 generation/build | SLC 5.11, GSDK 4.5.1 | `silabs-tools/slc_cli/`, `silabs-tools/gecko_sdk/` |
| Simplicity Commander | EFR32 inspection/recovery | Silabs pre-built tool | `silabs-tools/commander/` |

The RTL8196E uses a Lexra core without standard MIPS unaligned-access
instructions. Do not replace the supplied compiler with a generic
`mips-linux-gnu-gcc`.

EFR32 Series 1 is no longer supported by recent Silabs SDK lines. The on-chip
firmware intentionally builds against Gecko SDK 4.5.1; the modern EmberZNet 8.x
path moves the stack to host-side `zigbeed` rather than compiling 8.x for the
radio.

## Build targets

### Complete RTL8196E system

```bash
./3-Main-SoC-Realtek-RTL8196E/build_rtl8196e.sh
BOARD=sengled-e39-g8c ./3-Main-SoC-Realtek-RTL8196E/build_rtl8196e.sh
KERNEL=7.3 ./3-Main-SoC-Realtek-RTL8196E/build_rtl8196e.sh
```

Reference: [RTL8196E Linux system](../3-Main-SoC-Realtek-RTL8196E/README.md).

### EFR32 firmware

```bash
./2-Zigbee-Radio-Silabs-EFR32/build_efr32.sh
./2-Zigbee-Radio-Silabs-EFR32/build_efr32.sh ncp rcp
BOARD=sengled-e39-g8c ./2-Zigbee-Radio-Silabs-EFR32/build_efr32.sh ncp
```

Reference: [EFR32 radio firmware](../2-Zigbee-Radio-Silabs-EFR32/README.md).

Each top-level builder supports targeted work; run it with `--help` before
assuming a target name or environment variable.

## Where the Lexra toolchain comes from

The RTL8196E's Lexra core lacks some MIPS instructions and has a few of its own,
so the cross toolchain (`mips-lexra-linux-musl`) is built from a recipe kept in
the platform repository
[rtl8196e-linux](https://github.com/jnilo1/rtl8196e-linux), in `toolchain/`, at
the commit named by `../platform.pin`. The recipe is not copied here.
`build_toolchain.sh`, `install_deps.sh`, `build_docker_image.sh` and the kernel
build use `PLATFORM_SRC` when it is set (it must be at the pinned commit).
Otherwise they fetch the pinned commit into `../.platform/`, which needs git and
network access the first time.

The recipe works as follows:

- **Alpine Linux edge is the source of truth** for binutils, GCC and musl: the
  versions (binutils 2.45.1, GCC 15.2.0, musl 1.2.6) and the downstream patches
  Alpine applies to them. The source archives are the upstream releases Alpine
  builds from; they are checked against Alpine's SHA-512 (`sources.sha512`). The
  kernel headers (Linux 6.16) are checked against kernel.org's published digest.
- **Lexra support** is one patch per component, applied after Alpine's.
- **crosstool-NG** (1.29.0, pinned and checksummed) only orchestrates: it
  downloads the archives, applies the patches, builds the toolchain in order and
  installs it under `x-tools/`. Its own bundled patches are not used. The
  recipe's `install_crosstool_ng.sh` installs that release, without root, into
  `x-tools/crosstool-ng-1.29.0/`.

`./build_toolchain.sh` here runs the recipe's `install_crosstool_ng.sh` (nothing
to do once installed), then its `build_toolchain.sh`, which first downloads,
then verifies every archive, then builds offline from the verified copies. The installed toolchain records a fingerprint
of the recipe it was built from, and every RTL8196E build checks it: after a
recipe change, the build asks for a rebuild instead of silently using a
toolchain made from other patches.

## Directory map

| Path | Purpose |
| --- | --- |
| `build_toolchain.sh` | Installs the pinned crosstool-NG and builds the Lexra toolchain into `../x-tools/` from the pinned platform's recipe (`toolchain/` of rtl8196e-linux, where `TOOLCHAIN_UPDATE.md` holds the version history and bump procedure) |
| `build_docker_image.sh` | Builds the Docker image with that recipe as a build context |
| `11-realtek-tools/` | `cvimg`, legacy LZMA, and device-side flash utilities |
| `12-silabs-toolchain/` | Silabs tool download and environment setup |
| `12-silabs-toolchain/downloads/` | Drop-in for `slc-cli` / Commander archives downloaded in a browser |
| `Dockerfile` | Reproducible Ubuntu 22.04 environment |
| `install_deps.sh` | Native installation orchestrator |

## Troubleshooting

### Downloads or Docker build fail

Toolchain setup downloads several upstream archives and can fail transiently.
Retry the same command first.

If the failure names `slc_cli_linux.zip` or `SimplicityCommander-Linux.zip`,
retrying will not help: since 2026-10-22 silabs.com refuses command-line
downloads (`403 Forbidden`) while a web browser still gets the files. Download
the archive in a browser, save it under the same name in
`12-silabs-toolchain/downloads/`, and run the same command again — both the
native installer and the Docker build use a file found there instead of
downloading it. Details in
[`12-silabs-toolchain/downloads/README.md`](12-silabs-toolchain/downloads/README.md).

For a deliberately clean Docker retry:

```bash
./build_docker_image.sh --no-cache
```

### `slc-cli` or Gecko SDK is missing

Confirm `silabs-tools/env.sh` exists and that the SDK download completed. Source
it for manual tool use:

```bash
. ./silabs-tools/env.sh
```

Normal EFR32 build scripts source it automatically.

### Toolchain not found

Keep the generated directories at their default project-relative locations or
put the compiler explicitly on `PATH`. The Lexra compiler and the Realtek tools
are x86-64 host programs; the i386 compatibility libraries are needed only by
Commander's 32-bit helper (see "Architecture" above).

### Git LFS content is incomplete

The Gecko SDK needs Git LFS. Verify `git lfs version`, then fetch the missing
objects in the relevant checkout. Both supported setup methods install Git LFS.
