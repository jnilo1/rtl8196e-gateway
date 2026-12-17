# 2-Zigbee-Radio-Silabs-EFR32 — EFR32MG1B Firmwares

Everything that runs on the Silabs side of the gateway: bootloader, Zigbee NCP, Zigbee RCP,
OpenThread RCP, and a standalone Zigbee router. All firmwares are built, maintained, and
flashable over-the-air from the RTL8196E side — no SWD is required once the Stage 1
bootloader is in place.

## Target hardware

- **MCU**: EFR32MG1B232F256GM48 — Series 1, Cortex-M4, 256 KB flash, 32 KB RAM.
- **Link to RTL8196E**: UART1, 115200 baud (NCP) / 460800 (RCP, OT-RCP) default
  (up to 892857 with the in-kernel UART bridge on kernel 6.18; the Gecko bootloader is
  fixed at 115200 — `SL_SERIAL_UART_BAUD_RATE` in `btl_uart_driver_cfg.h`, no autobaud),
  with **hardware flow control RTS/CTS
  mandatory** for every application firmware we ship (NCP, RCP, OT-RCP, Router). Pins
  PA4 = RTS, PA5 = CTS. Boards without RTS/CTS wiring (third-party ports, e.g. the
  Sengled G4) can instead pair a software-flow firmware build (GSDK
  `uartFlowControlSoftware`) with the bridge's `flow_control=sw` (bridge v1.2+).
  The bootloader itself runs **without** flow control
  — it's a one-shot Xmodem path.
- **Flashing**: OTA via `universal-silabs-flasher` over SSH from the RTL8196E
  (`flash_efr32.sh` at the repo root). SWD on header J1 is only needed to install Stage 1
  of the bootloader on a virgin chip.

## Series 1 deprecation — the load-bearing detail

EFR32MG1B is **not supported by recent Silabs SDKs** (EmberZNet 8.x / Simplicity SDK
2025.x). This project builds every firmware from **Gecko SDK 4.5.1** against EmberZNet
7.5.2; the 4.5 line is the last that still targets Series 1. The Sengled G4
prebuilts are built on it too, at release time only (no G4 on the bench).

The *original contribution* of this directory is that the **RCP** firmware — although built
from GSDK 4.5 — is binary-compatible with `zigbeed` from Simplicity SDK 2025.x running
**EmberZNet 8.2.2**. Because the RCP only implements the 802.15.4 PHY/MAC and talks CPC to
the host, the Zigbee stack itself lives in `zigbeed` on an x86/ARM host (never on the
RTL8196E — no MIPS build of zigbeed exists), reached over the gateway's TCP:8888 bridge; that host-side
stack can be a modern 8.2.2 build exposing **EZSP v18** to Z2M/ZHA. Result: a Series 1
radio that a user-space app sees as an EZSP v18 coordinator.

This is documented in `25-RCP-UART-HW/EMBERZNET-8.x-GUIDE.md` — read it before touching
anything in `25-*/`.

## The five firmwares

| Firmware | What runs on EFR32 | Host-side partner | Exposed protocol | Source |
|---|---|---|---|---|
| **Bootloader** (2-stage) | Gecko UART Xmodem bootloader | — | Xmodem @ 115200, no flow ctrl | `23-Bootloader-UART-Xmodem/` |
| **NCP-UART-HW** | Full EmberZNet 7.5.2 stack | Z2M / ZHA (direct serial) | EZSP v13 @ 115200, RTS/CTS | `24-NCP-UART-HW/` |
| **RCP-UART-HW** | 802.15.4 PHY/MAC only | `cpcd` → `zigbeed` 8.2.2 (+ optional `otbr-agent`, same-channel multi-PAN) | CPC → EZSP v18 (+ Spinel) | `25-RCP-UART-HW/` |
| **OT-RCP** | 802.15.4 PHY/MAC only | `otbr-agent` (OpenThread) | Spinel/HDLC | `26-OT-RCP/` |
| **Z3 Router** | Standalone Zigbee 3.0 router | — (mesh extender) | — | `27-Router/` |

### 2-stage bootloader

- **Stage 1** (BSL) — 2 KB at `0x0000`. Not updatable over UART or OTA; SWD only. Flashed
  once, never touched again.
- **Stage 2** (main Gecko bootloader) — 14 KB at `0x0800`. Itself updatable over UART
  Xmodem through Stage 1.
- **Application** — 200 KB at `0x4000`. Updatable via Xmodem through Stage 2. A combined
  Stage-2 + application `.s37` is produced for one-shot updates.

Artifacts: `bootloader-uart-xmodem-2.4.2.gbl`, `*-combined.s37`.

## Directory layout

```
2-Zigbee-Radio-Silabs-EFR32/
├── README.md, CHANGELOG.md
├── POST-MORTEM-bootloader-recovery.md
├── build_efr32.sh              top-level builder — auto-detects silabs-tools/
├── make-all-bauds.sh           builds the committed firmware × baud matrix
├── 20-EZSP-Reference/          EZSP / EmberZNet protocol docs (reference, not built)
├── 21-Simplicity-Studio/       IDE setup, custom firmware building guide
├── 22-Backup-Flash-Restore/    universal-silabs-flasher notes, backup/restore flows
├── 23-Bootloader-UART-Xmodem/  2-stage Gecko bootloader sources + patches
├── 24-NCP-UART-HW/             NCP firmware (EmberZNet 7.5.2, EZSP v13)
├── 25-RCP-UART-HW/             RCP firmware + cpcd/ + zigbeed/ + rcp-stack/ + docker/
│                               + EMBERZNET-8.x-GUIDE.md (the novel Series-1 → 8.x story)
├── 26-OT-RCP/                  OpenThread RCP + docker stacks (otbr)
└── 27-Router/                  Standalone Zigbee 3.0 router SoC firmware
```

## Building

All builds go through `build_efr32.sh`, which:

1. Sources `silabs-tools/env.sh` (provided by `1-Build-Environment/12-silabs-toolchain/`)
   to put `slc`, `commander`, and ARM GCC 12.2 on `PATH`, and to export `GECKO_SDK`,
   `ARM_GCC_DIR`, and the load-bearing `JAVA_TOOL_OPTIONS=-Duser.home=<silabs-tools>`
   (see `1-Build-Environment/CLAUDE.md`).
2. Runs `slc generate` + `make` against Gecko SDK 4.5.1, targeting
   `EFR32MG1B232F256GM48`.

Each firmware subdir keeps the **slc project config** plus a `patches/` tree that overlays
on top of the generated project (flow-control enable, PA4/PA5 pinmux, VCOM routing, etc.).
`firmware/` holds the built `.gbl` / `.s37` outputs committed into the repo so users can
flash without rebuilding.

### `BOARD=` (per-board builds) — `boards/<board>/board.env`

`build_efr32.sh`, every per-firmware sub-build and `flash_efr32.sh` take `BOARD=` (default
`lidl`). `boards/<board>/board.env` packages the chip OPN (`BOARD_TARGET_DEVICE`), the UART
routing (`BOARD_UART_*`) and the per-board keys below; `boards/README.md` is the porting
contract. Don't leak SDK enum names into `board.env`.

**Lidl is the byte-identity reference.** `boards/lib_uart_config.sh` substitutes the routing
into the slc-generated VCOM header value-only (alignment preserved), so `BOARD=lidl` is a
strict no-op: NCP, Router and both bootloader artefacts (`.gbl`, `-combined.s37`) rebuild
byte-identical, and the VCOM headers match their `patches/` reference. OT-RCP and RCP are not
byte-reproducible (an embedded build-id differs by ~7-13 bytes run-to-run); for them the proof
is the byte-identical generated VCOM header and slcp.

**Flow control** is `hw|none|sw` in `board.env`, mapped per build script:

- NCP and Router: `sw` → `uartFlowControlSoftware`, a first-class SDK option (the autogen init
  keys off the `_FLOW_CONTROL_TYPE` token, no patch).
- RCP: CPC has no software flow control (its driver is WITH_HWFC/WITHOUT_HWFC only), so `sw`
  is clamped to `usartHwFlowControlNone` and `flash_efr32.sh` records
  `FIRMWARE_FLOW_CTRL=none`. The chip's flow partner is the in-kernel bridge (cpcd talks TCP
  to it, `uart_hardflow` never applies); a bridge running `sw` against unescaped CPC frames
  would eat in-frame 0x11/0x13 as flow control.
- OT-RCP picks its UART backend from the flow mode: `hw|none` → `uartdrv_usart` (DMA; sw flow
  only partial per Silabs), `sw` → `iostream_usart` (complete XON/XOFF, per-byte IRQ, CRLF
  conversion off in our header — with that setting iostream carries spinel correctly).
  `UART_DRIVER=` forces a backend; the driver is always spelled in the filename
  (`…-hw-iostream` vs the default `…-hw-uartdrv`), so `flash_efr32.sh`'s exact globs never
  resolve a forced build.
- Bootloader: consumes only the routing subset (`apply_uart_routing`); its header has no
  CTS/RTS or flow-type defines, and the Xmodem path always runs flow-off.

**Bootloader GPIO activation is board-conditional.** The SDK's `bootloader_gpio_activation`
component is added, with its pin written active-LOW into `config/btl_gpio_activation_cfg.h`,
only when `board.env` sets `BOARD_BTL_ACTIVATION_PIN="<port> <pin>"` (G4: `"B 15"`). Without it
`enterBootloader()` has one door, in-band (system-request reset + bootloader reset reason, what
USF triggers via EZSP/CPC/Spinel): an nRST pulse is not one, so `blmode_pulse` is inert, and a
wedged app — or the Router, which speaks no probe protocol — leaves no way in. Lidl declares no
pin on purpose: no EFR32 pin is routed to a SoC GPIO on that PCB
(`POST-MORTEM-bootloader-recovery.md`). Two traps: the slcp `component:` list indents at
**column 0** (a two-space `- {id: …}` insert = "Project could not be loaded"), and slc leaves
the pin block unset with a `#warning` because we build against a bare part — hence the sed +
hard assertion in the script.

**The bootloader version is load-bearing, not cosmetic.** The chip installs a stage-2 `.gbl`
over UART only if its version word is *strictly greater* than the running one
(`btl_comm_xmodem_common.c`, `if (new > running)` with no else), and it decides that after
staging the image at `BTL_UPGRADE_LOCATION` = `0x8000`, inside app space — so a same-version
reflash reports success, destroys the application and leaves the old bootloader running. The
word is `major<<24 | minor<<16 | customer`; `2.4` is Silabs', the low 16 bits are the SDK's
`#ifndef`-guarded *customer* field, owned per board via `BOARD_BTL_CUSTOMER` (lidl `2`, G4 `3`).
**Bump that key on any change to that board's bootloader binary**, or the new image can never
reach a unit running the old one. The effective define lives in the slc-**generated**
`config/btl_core_cfg.h`, not in the SDK's `btl_config.h`. `flash_efr32.sh` refuses a non-newer
bootloader before uploading and re-reads the version off the chip afterwards.

**`slc generate` needs `--toolchain gcc`**: without it the command is ambiguous and can embed
the IAR-built `first_stage.s37` instead of the GCC one (different Silabs binaries, same chip);
`build_bootloader.sh` pins it. Only the `-combined.s37` embeds the first stage. On MG13 the
bootloader lands in the dedicated region at `0x0FE10000` (xg13 first stage verified == SDK
prebuilt), vs main-flash `0x0` on MG1B.

**Device id.** The NCP and Router `.slcp` pin the lidl MCU as a `{id: EFR32MG1B…}` device
component; the build scripts `sed` it to `${TARGET_DEVICE}` before `slc generate` (a no-op for
lidl). Without that, `--with MG13` pulls both families and the link fails on duplicate symbols
— the EMU config error that comes with it (a dropped `SL_DEVICE_INIT_EMU_EM4_VSCALE`) is a red
herring. OT-RCP's slcp has no device component. The Router build mirrors `build_ncp.sh` (same
iostream VCOM header, same device-id and flow-token seds).

**Sengled G4 (`sengled-e39-g8c`).** MG13P OPN, `BOARD_UART_FLOW=sw` (no RTS/CTS wiring), UART on
USART0 PA0/PA1 like Lidl (confirmed on hardware). NCP (115200), OT-RCP (230400), Router (115200)
and the bootloader ship prebuilt; the G4 RCP is build-it-yourself (`BOARD_RCP_BAUDS=""` keeps it
out of `make-all-bauds.sh`, whose RCP row uses `${…-…}` so an empty key means "none"). The
evidence behind each image differs — NCP and bootloader validated on G4 hardware, OT-RCP built
from the sources measured at 230400 on a G4, RCP and Router never run on a G4 — and the
per-firmware table in `boards/README.md` is the reference; keep it honest when adding an image.
`BOARD_RCP_DEFAULT_BAUD` / `BOARD_OT_RCP_DEFAULT_BAUD` point `flash_efr32.sh` at 230400 (460800
overruns the host's 16-byte FIFO on a board without RTS/CTS), and `BOARD_*_BAUDS` declare the
matrix `BOARD=<board> ./make-all-bauds.sh` rebuilds (it derives flow/driver/suffix like the
build scripts). The lidl RCP ships at 460800 only.

**Filenames.** Non-lidl outputs carry a `-<board>` suffix in the flat `firmware/` dir. Every
baud-bearing prebuilt carries a `-<flow>` field as built (RCP `sw` → `none`), OT-RCP also
`-<driver>`. Legacy no-baud artefacts (`ot-rcp.gbl`, `ncp-uart-hw-7.5.1.gbl`, …) carry neither
and are never glob-resolved.

**Flash side (`flash_efr32.sh`)** takes `BOARD=` or `--board`. It resolves the NCP/OT-RCP/Router
GBL with globs anchored on the flow field (`ncp-uart-hw-*-<baud>-<flow>.gbl`,
`ot-rcp-<baud>-<flow>-<driver>.gbl`, with `<flow>`/`<driver>` computed from the board's
`BOARD_UART_FLOW`); the lidl bootloader keeps a pinned exact path (no baud in its filename to
anchor a safe glob). Because it always runs against a live gateway, it reads
`/proc/device-tree/model` in its SSH detect block and **hard-refuses a board mismatch**
(`lidl`→"Lidl", `sengled-e39-g8c`→"Sengled"; the effective board defaults to `lidl`, so a
forgotten `BOARD=` on a G4 is caught). `--force` overrides; an unreadable model skips the check.

## Flashing

- **Normal path** — `flash_efr32.sh` at the repo root ships the `.gbl` to the gateway over
  SSH, then invokes `universal-silabs-flasher` to push it through the Gecko bootloader.
  Works for Stage 2 and application; no SWD.
- **Recovery path** — J1 SWD + Simplicity Commander. Needed only if Stage 1 is corrupted
  or on a virgin chip.

## Gotchas

- **Do not regenerate slc projects without re-applying the `patches/` overlay** — a plain
  `slc generate` will strip RTS/CTS, VCOM routing, and the Lidl pinmux, producing a
  firmware that looks fine but hangs the UART under load.
- **Flow control is non-negotiable for NCP/RCP/OT-RCP/Router — both ends must engage it.**
  Chip side: the firmware's RTS/CTS patches in each `2*-/patches/` overlay (PA4=RTS,
  PA5=CTS, mandatory). Host side:
  - For Z2M/ZHA via the in-kernel UART bridge → the boot-time default comes from the
    devicetree (`flow-control = "hw"` in `rtl8196e.dts`), not from `S50uart_bridge`;
    runtime override via the bridge sysfs `flow_control` (`0`/`none`, `1`/`hw`,
    `2`/`sw` — readback is always numeric). `flash_efr32.sh` flips it to `0` for the
    Xmodem transfer and restores it afterwards.
  - For `otbr-agent` (OT-RCP path) → `S70otbr` passes `&uart-flow-control=true` in the
    spinel radio URL so otbr-agent sets `CRTSCTS` on `/dev/ttyS1` and the kernel
    8250 driver engages `MCR_AFE` (added v3.3.0, fixes #89). **OpenThread treats
    `uart-flow-control` as a presence flag** — any value, even `=false`, enables
    CRTSCTS — so for a board without RTS/CTS (`FIRMWARE_FLOW_CTRL=none|sw`) the
    parameter must be omitted from the URL entirely (#142).
  Without the host-side flag, the chip's RTS/CTS becomes a one-way handshake the kernel
  ignores; the 16-byte RX FIFO can overrun under burst at 460800, frames are corrupted,
  and the EmberZNet/Spinel link decoheres.
- **zigbeed is 8.2.2 only** — the 7.5.1 host build was removed (its EZSP v13 is what the
  on-chip NCP already provides). `zigbeed/` carries a project-owned EZSP transport
  (`serial_adapter_posix.c`, PTY or native `tcp-listen://`) substituted into the
  slc-generated tree; never commit Silicon Labs' own `serial_adapter.c` (MSLA).
- **The `cpcd-zigbeed` image needs slc-cli, which silabs.com no longer serves to
  scripts** (403 to curl/wget since 2026-10-22, GitHub runners included: run
  `42611116132` on 2026-11-09). The Dockerfile takes `slc_cli_linux.zip` from the
  `slc_cli` named build context (`--build-context slc_cli=<folder>`), unpacks, uses
  and deletes it in one `RUN`, so no layer and no `cache-to mode=max` entry holds it
  (checked by scanning an exported local cache). In CI, the workflow fetches the zip
  from a release asset of a **private** repo the maintainer owns, named by two
  repository variables of the public repo, `SILABS_ASSETS_REPO` (`owner/repo`) and
  `SILABS_ASSETS_RELEASE` (the release tag), with the read-only secret
  `SILABS_ASSETS_TOKEN` (fine-grained PAT, *Contents: read* on that repo only).
  None of the three is in the tree. Unset, the build falls back to silabs.com and
  fails with a clear message. The archive is a Silicon Labs file under their
  licence: keep it private, never in the tree, an image, a cache or an artifact.
  The MSLA clauses on copies and on hosted use were not read here (silabs.com
  unreachable); whether a private copy is acceptable is the maintainer's call.
- **Series 1 is a dead-end for Silabs**: don't chase GSDK upgrades past 4.5.x for the
  on-chip firmware. The 8.x story only works because the stack moved to the *host*
  (`zigbeed`), not the chip.
- **Bootloader Stage 1 lives on SWD only.** Any workflow that "upgrades the bootloader
  OTA" is upgrading Stage 2 — Stage 1 is untouchable without hardware access.

## When to work in this directory

- Building, tweaking, or bumping EFR32 firmwares.
- Debugging CPC / EZSP / Spinel behaviour on the Silabs side.
- Porting a new stack variant onto Series 1 (tread carefully — see `EMBERZNET-8.x-GUIDE.md`).
- `cpcd` and `zigbeed` run on an external host and live here (`25-RCP-UART-HW/`); the
  on-gateway `otbr-agent` (OT-RCP path) ships in `3-Main-SoC-Realtek-RTL8196E/34-Userdata/`.
