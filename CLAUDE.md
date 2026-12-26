# RTL8196E Gateway — Open Linux Firmware

## Overview

Open-source firmware replacement for RTL8196E-based smart home gateways — the Lidl
Silvercrest SmartHome Gateway (Tuya-based), the Sengled Smart Hub G4, and other boards of
the same family — turning them into a local Zigbee coordinator, Thread Border Router, or
standalone router. The
repo ships pre-built images, rebuild recipes, hardware documentation and flashing utilities.
Documentation site is built from this tree via MkDocs (`mkdocs.yml`).

## Hardware: two SoCs, one UART bridge

The gateway contains **two independent chips** that must be understood and flashed separately:

- **Realtek RTL8196E** — Lexra RLX4181 MIPS, 400 MHz CPU / 200 MHz LX bus (the bus clock
  feeds UART and timer), single-core, non-coherent DMA. Runs our custom bootloader +
  Linux 6.18 (default) or 7.3 + BusyBox rootfs + JFFS2 userdata on 16 MB SPI NOR
  (GD25Q127C). Hosts the
  network stack (Ethernet), userland apps, and acts as the host for the Zigbee radio.
- **Silabs EFR32MG1B** — Cortex-M4 Zigbee/Thread 802.15.4 radio. Firmware variants: NCP
  (EmberZNet EZSP), RCP (CPC / multi-PAN), OT-RCP (OpenThread), or standalone Zigbee router.

**Interaction:** the EFR32 is wired to the RTL8196E over **UART1** (115200 baud default,
up to 892857 with the kernel 6.18 in-kernel bridge; the Gecko bootloader also runs
at 115200 — build-time constant, not auto-detected).
Depending on the EFR32 firmware:

- `NCP-UART-HW` → EZSP frames over UART → Z2M/ZHA (on-device or remote via the in-kernel
  UART↔TCP bridge on TCP:8888 — see `rtl8196e-uart-bridge` in the 6.18 kernel tree).
- `RCP-UART-HW` → CPC protocol → `cpcd` daemon on RTL8196E → `zigbeed` (Zigbee stack) +
  optional OpenThread concurrently (multi-PAN).
- `OT-RCP` → OpenThread spinel → `otbr-agent` for Thread Border Router.

The UART↔TCP bridge is an in-kernel driver (`CONFIG_RTL8196E_UART_BRIDGE=y` on
kernel 6.18), replacing the former userspace `serialgateway` daemon from v3.0
onwards. Design rationale and operator reference live next to the code, in the
platform repository rtl8196e-linux (see "Kernel port" below):
`kernel/files-6.18/drivers/net/rtl8196e-uart-bridge/`
(`README.md` + `DESIGN.md` + `SECURITY.md`).

## Top-level layout and routing

Route work to the relevant subtree — each has its own build scripts, docs, and a
specialized `CLAUDE.md` holding the per-edit knowledge for that area. Each subtree also
carries an `AGENTS.md` that is a symbolic link to it, for agents that don't read
`CLAUDE.md` (see "Two agent-instruction files" below) — edit `CLAUDE.md` only.

| Path | Purpose |
|---|---|
| `0-Hardware/` | PCB photos, pinouts, chip datasheets, J1 serial/SWD header |
| `1-Build-Environment/` | Docker image + native setup: Lexra MIPS gcc, ARM gcc, slc-cli |
| `2-Zigbee-Radio-Silabs-EFR32/` | EFR32 firmwares: bootloader, NCP, RCP, OT-RCP, router (subdirs `20-`…`27-`) |
| `3-Main-SoC-Realtek-RTL8196E/` | RTL8196E Linux system: bootloader, kernel, rootfs, userdata, migration (subdirs `30-`…`35-`) |
| `backup_gateway.sh`, `restore_gateway.sh`, `flash_*.sh`, `build_fullflash.sh`, `create_fullflash.sh` | Top-level flashing/backup helpers |
| `lib/` | Shared shell helpers: flash scripts (`lib/ssh.sh`, `lib/gwconf.sh`), builds (`lib/platform.sh`, `lib/lexra_toolchain.sh`, `lib/fetch_source.sh`) |
| `mkdocs.yml`, `requirements-docs.txt` | Documentation site build |
| `platform.pin` | Revision of rtl8196e-linux the kernel and the Lexra toolchain are built from |

## Kernel port: rtl8196e-linux

The kernel port — Lexra architecture patches, the custom drivers and their documentation,
board devicetrees, the Kconfig fragment, the Lexra toolchain recipe, the I-MEM tools and
the table of kernel lines — lives in the platform repository **rtl8196e-linux**, shared
with other RTL8196E firmwares. `platform.pin` names the revision this firmware builds
from; `3-Main-SoC-Realtek-RTL8196E/32-Kernel/build_kernel.sh` builds it from the checkout
named by `PLATFORM_SRC`, or else fetches the pinned commit into `.platform/`, with this firmware's kernel configuration, I-MEM policies and
layouts, cvimg and release stamp, and refuses any other revision unless
`PLATFORM_UNPINNED=1`.

- A kernel source change is a platform commit, followed here by a `platform.pin` bump.
  The platform's own `CLAUDE.md` holds its rules (English only, including pull requests).
- The Lexra toolchain recipe exists only in the platform (`toolchain/`), and it builds
  the whole firmware, not just the kernel: `1-Build-Environment/build_toolchain.sh`,
  `install_deps.sh` and `build_docker_image.sh` take it from the pinned platform, with
  the crosstool-NG release it pins (installed by its `install_crosstool_ng.sh`), and
  every Lexra build checks the installed toolchain against it (`lib/lexra_toolchain.sh`).
  A toolchain change is a platform release followed by a `platform.pin` bump here.
- `lib/platform.sh` is the one place that locates the platform (`PLATFORM_SRC`, or the
  pinned commit fetched into `.platform/`).

## GitHub workflow

- **Issues** — bug reports and actionable problems.
- **Discussions** — Q&A, help, general conversation (linked from `README.md`). Prefer
  Discussions for open questions before filing an Issue.
- **CI** (`.github/workflows/`): `docs.yml` (builds and deploys the MkDocs site) and
  `docker-cpcd-zigbeed.yml` (builds and publishes the multi-PAN cpcd+zigbeed container).
- No `ISSUE_TEMPLATE/` is defined; triage is manual.

## Branches and releases

| Branch | Role |
|---|---|
| `main` | Releases only. Every commit on `main` is a release, tagged `vX.Y.Z`; the install guide clones it, so it must always build and flash. |
| `dev` | Development. Pull requests target `dev`. |

- A release merges `dev` into `main`, tags the merge commit and publishes a GitHub
  release with its notes. A version bump touches, together,
  `3-Main-SoC-Realtek-RTL8196E/VERSION`, `34-Userdata/skeleton/etc/version` and
  `etc/motd`, and the CHANGELOG headings; the kernel images are rebuilt after it, since
  `uname -r` carries the version.
- Prebuilt images (kernels, EFR32 firmwares) are rebuilt and committed in the release
  commit; on `dev` they can lag their sources.
- History up to v4.9.0 is one squashed commit per release. Development history starts
  with `dev`.

Release checklist when `platform.pin` moves to new kernel point releases. It gathers the
rules above and those of `32-Kernel/CLAUDE.md`, `32-Kernel/scripts/imem/README.md` and
`32-Kernel/PERFORMANCE.md`; it adds no threshold. The bump is one unit: the pin alone would
build kernels with an empty I-MEM window.

- [ ] `platform.pin` names a published platform release, by tag and commit.
- [ ] One I-MEM policy per kernel line, for the exact point release
      (`32-Kernel/scripts/imem/policies/<version>.tsv`), after the structural checks of the
      build. A failed check reopens the campaign; it is never waived.
- [ ] The selection of each policy counts a UDP TX trace besides the TCP ones: a policy
      selected on TCP only cost UDP TX in v4.9.2.
- [ ] If the toolchain fingerprint changed: toolchain rebuilt, then every committed program
      of `33-Rootfs/` and `34-Userdata/`, and the bootloader compared with the committed one.
- [ ] Release bench on a gateway, for each kernel line, from a fresh flash and boot
      (`32-Kernel/scripts/bench_release_iperf3.sh`, 11 TX + 11 RX): TCP TX median less than
      2 Mbit/s below the previous release, RX not under 88, zero retransmissions, no
      `WARNING`/`BUG`/`Oops` in dmesg. Flashing a gateway needs its own approval.
- [ ] QEMU prediction for each kernel line, from the released `vmlinux`, recorded before its
      bench: `tests/qemu/nat/calibrate.py` of the pinned platform, with its frozen
      `costs.json` (never `--fit`; a new fit is a separate change that shows the error
      before and after). One line per release and kernel in
      `32-Kernel/qemu_predictions.tsv`, and the "QEMU prediction" table of
      `PERFORMANCE.md`. It never replaces the bench on a gateway.
- [ ] Version bump (files above), then the four images, `{lidl, sengled-e39-g8c}` ×
      `{6.18, 7.3}`, rebuilt from the pinned platform. No image built with
      `PLATFORM_UNPINNED=1` is shipped.
- [ ] `PERFORMANCE.md` rows from the bench, policy table of `scripts/imem/README.md`, kernel
      versions in `32-Kernel/README.md`, both CHANGELOGs. What was not measured is said so.
- Never force-push `main`, `dev` or a release tag.

## Gateway addresses are resolved, not hardcoded

No script carries a fixed gateway address any more. `lib/gwconf.sh` is the single
resolver, sourced by every host-side script (flash, backup, restore, bench). Order:
explicit CLI argument, then the script's env var (`LINUX_IP`, `RTL8196E_IP`, `GW_IP`,
`BOOT_IP`, `IPADDR`…), then `gateway.env` at the repo root (gitignored, template in
`gateway.env.example`), then `.gateway-state` (gitignored — what the last install wrote
and the last box reached), then a value derived from the LAN of the machine running the
script, then the historic `192.168.1.88` / `192.168.1.6`.

Three rules when touching it:

- **Reading the source of a value means calling `gwconf_resolve_gateway` /
  `gwconf_resolve_boot_ip`, not the echoing `gwconf_gateway_addr` / `gwconf_boot_ip`
  wrappers.** The wrappers exist for `X="${X:-$(...)}"`; a `$(...)` capture sets
  `GWCONF_ADDR_SOURCE` inside a subshell and throws it away. Same reason `gwconf_lookup`
  and `gwconf_subnet_addr` set variables instead of echoing.
- **Config files are parsed, never sourced** — they sit in the repo root and in `$HOME`.
- Scripts that reach a gateway call `gwconf_record_seen`; the provisioning scripts call
  `gwconf_record_install` at the point they write (or delete) `eth0.conf`, which is the
  only moment the chosen configuration is known.

Docs keep using `192.168.1.88` as the example address; the convention is stated once in
`docs/getting-started.md`.

## Two agent-instruction names: CLAUDE.md and AGENTS.md

Every directory that carries agent instructions holds `CLAUDE.md` (read automatically by
Claude Code) and `AGENTS.md` (the tool-neutral name other coding agents read).
`AGENTS.md` is a **symbolic link** to the `CLAUDE.md` beside it, so there is one text to
maintain — do not replace the link with a copy, and do not delete it.

- Edit `CLAUDE.md` only; keep the wording tool-neutral where it speaks of the agent.
- Cross-references point at `CLAUDE.md` files.
- Directories carrying them: repo root, `1-Build-Environment/`,
  `2-Zigbee-Radio-Silabs-EFR32/`, `3-Main-SoC-Realtek-RTL8196E/` and its `31-`…`34-`
  subtrees.

Tool-specific configuration (`.claude/`: skills, agents, settings) is not part of the
repository.

## Working in this repo with Claude

- Public repo — do not paste secrets, private keys, or user backups in commits or docs.
- All committed files (docs, code comments, commit messages) are written in **English**.
- Draft replies to GitHub Issues / Discussions are written under **`/tmp`** and submitted
  to the maintainer for review before posting — never at the repo root or anywhere in the
  tree, unless he explicitly asks otherwise.
- Commits follow Conventional-Commits style (`feat(...)`, `fix(...)`, `docs(...)`, `test(...)`).
  Do **not** add a `Co-Authored-By` trailer.
- When bumping a user-visible version, also update the MOTD to match.
- Kernel/driver perf work and the Ethernet driver rewrite live under
  `3-Main-SoC-Realtek-RTL8196E/32-Kernel/` — see that tree's `CLAUDE.md` before editing hot paths.
- Bootloader internals — the two-stage boot, the hard-coded DRAM bring-up, the
  reproducible build — live under `3-Main-SoC-Realtek-RTL8196E/31-Bootloader/`; read that
  tree's `CLAUDE.md` before touching `btcode/` or rebuilding `boot.bin`.
