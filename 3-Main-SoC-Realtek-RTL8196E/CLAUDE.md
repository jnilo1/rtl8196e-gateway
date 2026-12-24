# 3-Main-SoC-Realtek-RTL8196E — Linux System

Everything that runs on the main SoC of the gateway: bootloader, Linux kernel, rootfs,
userdata, migration tooling. This is the host side of the two-chip architecture — the
Silabs EFR32 Zigbee radio (see `../2-Zigbee-Radio-Silabs-EFR32/`) hangs off a UART driven
by the Linux kernel here. This file holds the platform facts and cross-cutting gotchas;
the per-edit playbooks live in each subtree's own `CLAUDE.md`.

## Target hardware

- **SoC**: Realtek **RTL8196E** — Lexra **RLX4181** core, MIPS-I-like, single-core,
  **400 MHz CPU, 200 MHz LX bus** (the bus clock feeds UART and timer — the figure all
  baud-rate math uses), no FPU, non-coherent writeback L1. Not stock MIPS; see Lexra
  quirks below.
- **Memory**: 32 MB DDR, 16 MB SPI NOR — **GD25Q127C** (JEDEC `C8 40 18`; the
  bootloader prints it as "GD25Q128", the family name, plus the raw ID since V3.1;
  both names appear in logs).
- **Peripherals used**: Ethernet (1 port), UART (console + Zigbee radio link), SPI, GPIO,
  LEDs, hardware timer.
- **Zigbee radio link**: the EFR32 is wired to UART1 and exposed to the network via the
  in-kernel `rtl8196e-uart-bridge` driver on **TCP:8888** (configured via sysfs).

### Lexra quirks that shape the whole tree

- No 64-bit integer division → use the `div_u64()` family. 32-bit `div`/`divu` are native.
- No `sync` → the kernel emulates it, at about 1.2 µs each; the toolchain emits none since
  rtl8196e-linux v1.5.0. `ll`/`sc` do execute and musl uses them, but the kernel does not:
  its atomics disable interrupts instead (`cpu_has_llsc 0`). `lwl`/`lwr`/`swl`/`swr` (unaligned load/store) do
  execute on the RLX4181 and stay enabled in the toolchain.
- No CP0 `Count` register for profiling → clocksource is the RTL819x hardware timer
  (`timer-rtl819x.c`), 40 µs resolution (25 kHz tick).
- Non-coherent writeback L1 → every DMA path must invalidate/flush caches by hand —
  the single biggest source of Ethernet corruption on this platform. Use the
  `rtl8196e-eth` driver as the reference template for any new DMA code.

## Directory layout — detail lives in each subtree's CLAUDE.md

```
3-Main-SoC-Realtek-RTL8196E/
├── README.md, CHANGELOG.md, VERSION
├── build_rtl8196e.sh           top-level build orchestrator (kernel → rootfs → userdata)
├── flash_remote.sh             SSH → boothold → TFTP-flash a partition, no serial console
├── 30-Backup-Restore/          split a 16 MB fullflash, restore a flashed gateway
├── 31-Bootloader/              custom bootloader V3.2 → CLAUDE.md: internals, DRAM bring-up, reproducible build
├── 32-Kernel/                  Linux 6.18 + 7.3 → CLAUDE.md: dev workflow, driver inventory, perf baselines
├── 33-Rootfs/                  SquashFS (BusyBox + Dropbear) → CLAUDE.md: contents, BusyBox applet gotcha
├── 34-Userdata/                JFFS2 overlay → CLAUDE.md: init scripts, apps, flash env vars
└── 35-Migration/               Tuya → custom firmware migration guide (first install, serial FLW)
```

## Build & flash workflow

- **`build_rtl8196e.sh`** (here) orchestrates the full build: kernel → rootfs → userdata,
  consuming the Lexra toolchain from `../x-tools/mips-lexra-linux-musl/` (auto-detected;
  see `../1-Build-Environment/CLAUDE.md`).
- **`build_fullflash.sh`** (at the **repo root**) assembles the four partitions
  (bootloader + kernel + rootfs + userdata) into a single 16 MB `fullflash.bin`.
- **`flash_remote.sh`** (here) does an SSH-only partition update via the `boothold`
  mechanism — no serial console, custom firmware already running (step-by-step in
  `32-Kernel/CLAUDE.md`, bootloader requirement in `31-Bootloader/CLAUDE.md`).
  Usage: `./flash_remote.sh -y <bootloader|kernel|rootfs|userdata> [LINUX_IP]`.
  Both addresses are optional — `lib/gwconf.sh` resolves them from `gateway.env`,
  the last install, or this host's own LAN, and prints where the value came from.
- Per-partition scripts live in each subdirectory: `31-Bootloader/flash_bootloader.sh`,
  `32-Kernel/flash_kernel.sh`, `33-Rootfs/flash_rootfs.sh`, `34-Userdata/flash_userdata.sh`.
  All support `CONFIRM=y` for non-interactive use (an agent has no TTY).
- The top-level helpers (`backup_gateway.sh`, `restore_gateway.sh`, `flash_install_rtl8196e.sh`)
  auto-detect which state the gateway is in — reachable via SSH on Linux, or sitting at the
  bootloader prompt — and pick the right code path.

## Gotchas

- **Do not replace the Lexra toolchain with stock `mips-linux-gnu-gcc`.** RLX4181 lacks
  instructions that stock MIPS compilers will emit. See `../1-Build-Environment/CLAUDE.md`.
- **`devmem` takes physical addresses** — subtract `0xA0000000` from KSEG1 virtual
  addresses (`0xB8000040` → `devmem 0x18000040`).
- **Flash budget is real.** Adding a 500 KB binary to userdata is a visible fraction of
  the 12 MB JFFS2. Measure, don't guess.
- **BusyBox applet set is minimal — verify before scripting against the device.** Many
  common tools are absent (`tr`, `find`, `pkill`, `ifconfig`, …); full list and
  substitutes in `33-Rootfs/CLAUDE.md`.

## When to work elsewhere

- EFR32 firmware (NCP/RCP/OT-RCP) → `../2-Zigbee-Radio-Silabs-EFR32/`
- Toolchains, Docker image, cross-compiler installs → `../1-Build-Environment/`
- Hardware / pinouts / schematics → `../0-Hardware/`
