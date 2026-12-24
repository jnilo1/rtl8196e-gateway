# 32-Kernel — dev workflow

Practical notes for editing kernel sources, building, flashing, and testing,
plus the custom-driver inventory. The parent `../CLAUDE.md` covers the platform
facts (Lexra quirks, two-chip architecture). This file is the per-edit playbook.

**Gateway IP**: the bench box is `192.168.1.88` (Linux mode) and `192.168.1.6`
(bootloader mode) unless told otherwise; the examples below use these.
`../../lib/gwconf.sh` resolves the real addresses, so on another LAN they follow
that LAN.

## Where the kernel comes from

The kernel port lives in the platform repository **rtl8196e-linux**, shared with other
RTL8196E firmwares: the patches and the overlay (`kernel/files-<line>/`: arch port, custom
drivers and their documentation, devicetrees), the Kconfig fragment, the reference
configurations, the toolchain recipe, the I-MEM tools, and `kernel/lines.tsv`, which pins
the point release of each kernel line. `../../platform.pin` names the platform revision
this firmware builds from. This directory keeps what belongs to the firmware:

| Path | Role |
|---|---|
| `build_kernel.sh` | wrapper: locates the platform at the pinned commit (`lib/platform.sh`), then runs the platform's `kernel/build_kernel.sh` with this firmware's settings |
| `config-<line>-realtek.txt` | the full kernel configuration of each line |
| `scripts/imem/policies/`, `scripts/imem/layouts/` | the I-MEM policy and text layout of each pinned point release, chosen on this firmware's bench |
| `scripts/imem/` | the I-MEM campaign: the fixed-trace QEMU replay (`run_replay_campaign.sh`, the preferred method), the hardware-profiling fallback, the paired confirmation; the tools they call are the platform's `kernel/imem/` and `tests/qemu/` |
| `PERFORMANCE.md` | Ethernet throughput per release, on this firmware |
| `scripts/*.sh`, `tools/`, `flash_kernel.sh` | benches, LED/button/watchdog tests, on-gateway diagnostics, flashing |
| `kernel-img/<board>/kernel-<line>.img` | the shipped images |

**Two kernel lines**, selected with `KERNEL` (default `6.18`): **6.18** (production) and
**7.3**, each with its `config-<line>-realtek.txt` here and its point release in the
pinned `lines.tsv`.

Pre-built images live in `kernel-img/<board>/kernel-<line>.img` — four shipped
(`{lidl, sengled-e39-g8c}` × `{6.18, 7.3}`). `build_kernel.sh` writes straight into that
slot; the flash scripts resolve it from `BOARD`/`KERNEL` via `../../lib/kernel_image.sh`
(single source of truth for the known boards/lines). The 6.18 driver inventory below
applies to both lines (the 7.3 overlay carries the same custom drivers).

Those four combinations are the supported matrix, and a change is only complete when the
overlay source, the DTS, the driver documentation, the test scripts and the generated
image all describe the **same board and the same kernel line**. Build every combination a
change touches explicitly — the default `lidl`/`6.18` pair is not a proxy for the other
three.

Custom drivers under the platform's `kernel/files-<line>/drivers/` are from-scratch rewrites targeting modern
Linux APIs (regmap/syscon, devicetree, platform drivers):

| Subsystem | File(s) |
|---|---|
| Ethernet (NAPI, DMA, phylib) | `net/ethernet/rtl8196e-eth/{main,hw,ring,dt}.c` |
| UART↔TCP bridge (Zigbee path) | `net/rtl8196e-uart-bridge/` (+ `README.md`, `DESIGN.md`, `SECURITY.md`) |
| UART (8250-compatible) | `tty/serial/8250/8250_rtl819x.c` |
| SPI controller | `spi/spi-rtl819x.c` |
| GPIO bank | `gpio/gpio-rtl819x.c` |
| LEDs (PWM brightness modes) | `leds/leds-gpio-pwm.c` |
| Hardware timer / clocksource | `clocksource/timer-rtl819x.c` |
| IRQ controller | `irqchip/irq-rtl819x.c` |
| Watchdog | `watchdog/rtl819x_wdt.c` |

There is **no pinctrl driver**. Pin muxing is done ad hoc by the consumers:
`8250_rtl819x` (PIN_MUX_SEL bits 1/3/6 via syscon), `gpio-rtl819x` (pads B2–B6 via
PIN_MUX_SEL_2), `rtl8196e-eth` (PIN_MUX_SEL bits[4:3]) and the uart-bridge pulse paths.

The legacy Realtek SDK ethernet driver (~7000 lines) is **not shipped** in the
overlay. The behavioural-parity reference is the Realtek rtl819x SDK V3.4.7.3
(`rtl819x-SDK-v3.4.7.3-full-package`); use a local copy, the maintainer's or
your own. Do **not** download or look for this reference on SourceForge. The relevant vendor
files are under `drivers/net/rtl819x/` (notably `rtl_nic.c` and
`rtl865xc_swNic.c`).

Porting lessons (CP0, atomics, cache, clocksource, debugging a port that does not boot) are
in the platform's `docs/PORTING.md`, the UART divisor quirk in its 8250 driver `DESIGN.md`;
the full 5.10 → 6.18 post-mortem is in this repository's tag v4.8.2. The April 2026
Ethernet RX regression hunt is not in the tree; its
lasting rules live in the eth `DESIGN.md` (NAPI deferral, "Measuring inside the driver").

## Changing the kernel sources

A kernel source change — patch, driver, devicetree, driver documentation — is made and
committed in the platform checkout, following the platform's own `CLAUDE.md`; this
firmware then moves `../../platform.pin` to that commit. While the change is in progress,
build from the working checkout with `PLATFORM_UNPINNED=1`: the wrapper refuses a
platform whose HEAD is not the pinned commit, or has uncommitted changes, without it.
Never ship an image built that way.

The platform's build syncs the overlay into an expanded kernel tree on every run,
preserving mtimes, so an incremental build only recompiles what changed. The build tree
is `linux-<line>-rtl8196e/` in this directory (`BUILD_ROOT`), gitignored.

**Never edit `linux-6.18-rtl8196e/` or `linux-7.3-rtl8196e/` directly.** The next sync —
or any `clean` — overwrites the edit without a word. All custom code belongs in the
platform's `kernel/files-<line>/` or `kernel/patches-<line>/`, whose two lines stay
byte-identical wherever no kernel API difference forces them apart.

A `clean` rebuild (`./build_kernel.sh clean`) re-extracts the vanilla
tarball, reapplies patches, then overlays — useful after a toolchain
rebuild or when you suspect tree corruption. It takes ~5 min against the
~15 s of an incremental build. Reach for it only when a clean extraction is genuinely
justified: it is slow, and it papers over an incremental-build problem instead of
diagnosing it.

## Build

```bash
export PLATFORM_SRC=~/rtl8196e-linux       # optional: a checkout of the pinned revision
./build_kernel.sh                          # lidl / 6.18 → kernel-img/lidl/kernel-6.18.img
KERNEL=7.3 ./build_kernel.sh               # 7.3 line → kernel-img/lidl/kernel-7.3.img
BOARD=sengled-e39-g8c ./build_kernel.sh    # G4 dtb (default board lidl)
BOARD=sengled-e39-g8c KERNEL=7.3 ./build_kernel.sh
./build_kernel.sh clean                    # wipe build tree, rebuild from scratch
./build_kernel.sh menuconfig               # interactive config
```

Without `PLATFORM_SRC`, the wrapper fetches the pinned commit into `../../.platform/`
(from `PLATFORM_URL`, else `url=` in `platform.pin`) and reuses it. The wrapper takes the Lexra toolchain from `../../x-tools/`; the platform's build checks it
against the platform's recipe, the only one (the gateway builds its toolchain from it). See
`../../1-Build-Environment/CLAUDE.md` if it can't find it. Adding a board is a platform
change (devicetree, Kconfig entry, Makefile line in `kernel/files-<line>/`).

After every build, check the reported success and the embedded driver banner
(`strings vmlinux | grep rtl8196e`, or the runtime `dmesg` banner) — a stale banner is the
usual sign that the image you are about to flash is not the one you just built. Record the
image size/hash when it matters for the comparison at hand.

Minimum local checks for a source change:

```bash
git diff --check                            # whitespace damage, conflict markers
bash -n scripts/<edited>.sh                 # syntax-check any edited shell script
```

Kernel source changes get the platform's checks (`kernel/lint_patches.sh`, `cmp` across
lines), in the platform checkout.

For kernel C changes, run `checkpatch.pl` on the patch itself rather than the whole file.
Pre-existing warnings in a legacy driver are not automatically regressions — report *new*
warnings separately from inherited ones.

## Flash via `flash_remote.sh` (gateway running custom firmware)

**Building an image does not authorize flashing it.** Flash only when explicitly asked,
and state the board, the kernel line and the target IP before doing it.

Standard path — gateway already running our firmware, reachable over SSH at
`192.168.1.88`:

```bash
../flash_remote.sh -y kernel 192.168.1.88                       # lidl / 6.18 (defaults)
KERNEL=7.3 ../flash_remote.sh -y kernel 192.168.1.88            # flash the 7.3 line
BOARD=sengled-e39-g8c ../flash_remote.sh -y kernel <g4-ip>      # flash the G4 image
```

Never flash a Lidl image to a Sengled G4, or the reverse. `flash_remote.sh` reads
`/proc/device-tree/model` on the gateway and refuses a board-mismatched kernel
(`lidl` ↔ `sengled-e39-g8c`), but `--force` disables that guard — it is the only one.
`BOARD`/`KERNEL` default to `lidl`/`6.18`, so the standard path is unchanged.

`flash_remote.sh` does, in order: SSH in → arm `boothold` → reboot → wait
for bootloader at `BOOT_IP` (derived from this host's LAN, since boothold
hands the address over; see `../../lib/gwconf.sh`) → TFTP-flash → reboot
into the new kernel. The `-y` skips confirmation prompts. Total cycle ~30 s.

If the gateway lives at a different IP (lab move, second unit, etc.),
substitute it; same for `BOOT_IP=<other>` if the bootloader DHCP/static IP
differs.

## Confirm the new kernel is running

```bash
ssh root@192.168.1.88 'uname -a; uptime; dmesg | grep rtl8196e-eth'
# Linux rtl8196e-gw 6.18.x-rtl8196e-v<X.Y.Z> #N <build-date> mips GNU/Linux
```

The firmware release is stamped into the version string: `build_kernel.sh`
sets `LOCALVERSION=-rtl8196e-v<../VERSION>`, so `uname -r` names both the
vanilla kernel and the release, and the kernel partition self-identifies
after a kernel-only reflash. The build counter `#N` increments on every
rebuild — handy to confirm you didn't accidentally re-flash the previous
image.

`.88` is a development platform, but keep it recoverable: don't bundle a kernel flash with
unrelated rootfs/userdata changes, and don't reboot it merely because a build finished.

The target runs a minimal BusyBox — check `busybox --list` before scripting against tools
like `find`, `tr`, `od`, `ifconfig`, `pkill`, `bc` or `tee`. Dropbear ships no
sftp-server, so copy files with `scp -O`.

## Test

The full RX/TX iperf3 + retransmit-counter suite:

```bash
./scripts/test_rtl8196e_eth.sh "<short description>"
```

Drops a timestamped report under `test_results_YYYYMMDD_HHMMSS/`. The
authoritative per-release figures are the two tables in `PERFORMANCE.md`, in this
directory (it lived with the driver until the port moved to rtl8196e-linux; the full
campaign history is read with
`git show bb1c874:3-Main-SoC-Realtek-RTL8196E/32-Kernel/files-6.18/drivers/net/ethernet/rtl8196e-eth/PERFORMANCE.md`). Orders of magnitude:
- TCP RX (Ubuntu → gateway): **89.5–91.7 Mbit/s**, retrans ~0. Line rate
  (~94) is out of reach by design: the driver leaves TCP checksum
  verification to the stack rather than trusting the switch's
  uncharacterised checksum bits (`rtl8196e_rx_set_csum`), a measured
  ~2 % single-stream / ~4.4 % 8-stream integrity trade. `THR_RX_FLOOR` in
  `bench_release_iperf3.sh` is **88**.
- TCP TX (gateway → Ubuntu): median **~70 Mbit/s**, run-to-run spread
  **69.3–72.8** across sessions with no driver change. A single run can land
  anywhere in that band; compare medians, never single runs.

A **TX median 2 Mbit/s or more below the previous release's median** is a
regression (the noise floor bounds the noise, it does not excuse an offset
that reaches it), as are RX under 88 and **non-zero TCP retrans %**.

**Never touch the gateway while a bench is running.** No SSH, no `cat
/proc/...`, no "quick check" -- not even a one-line command. A dropbear login
does ed25519 public-key crypto on a 400 MHz core with no accelerator, costing
seconds of CPU, and during a TX test the gateway *is* the sender, so that CPU is
exactly what is being measured. On 2026-08-09 four such logins during a TX block
produced one rep at 55.7 against neighbours at 72.5 -- an apparent 17-point
stall that looked like a hardware glitch and was self-inflicted. Do every check
before the bench starts or after it ends.

**Bench from a fresh flash and boot, not from the box as it stands.** The
protocol is flash -> boot -> 45 s settle -> quiesce -> 15 s -> bench. A box that
has already run a suite is not comparable to one that has not: eight benches
chained without reboot on 2026-08-08 drifted **-0.206 Mbit/s per bench**, and
the reboot resets it.

Bench variability was measured on 2026-08-08 by reflashing one saved image
eight times: **byte-identical, TX sd 0.62–0.70, RX sd 0.47–0.50** (observed n=8
ranges 2.0 and 1.2–1.4). Quote the sd with its n, not the range: a range grows
with the number of observations.

There is **no threshold below which an effect is undetectable** — a paired mean
resolves well below the spread of single runs. An isolated delta smaller than
the observed range is simply uninterpretable on its own: it needs paired
repetition and an uncertainty interval. Code placement alone is worth up to
**3.8 on RX**.

## LED validation and persistence

The canonical visual test is `scripts/test_leds.sh`. It drives STATUS (GPIO/PWM) and LAN
(ASIC for bright/dim, GPIO mux for a true off) through ON → DIM → OFF. It leaves both LEDs
DIM by default; `LEAVE_DIM=0` restores the entry state. `AUTO=1 DWELL=<seconds>` is for
unattended runs — it is *not* visual approval, which requires an eye on the board.

`devmem` takes **physical** addresses: subtract `0xA0000000` from a KSEG1 address
(`0xB8000044` → `devmem 0x18000044`). Never write broad or guessed values to a shared
GPIO/pinmux register. The LAN LED pads, per board:

| Board | Pad | PIN_MUX_SEL_2 field mask | GPIO bit |
|---|---|---|---|
| `lidl` | B6 / `LED_PORT4` (GPIO line 14) | `0x3000` | `0x4000` |
| `sengled-e39-g8c` | B2 / `LED_PORT0` (GPIO line 10) | `0x3` | `0x400` |

`led_mode=off` is a true off only on the corrected Ethernet driver (since v2.24; the pinned
platform carries 2.27): the selected pad is muxed to an active-low GPIO and held physically high.
Older v2.23 images report `off` while the LED stays DIM. A temporary MMIO GPIO override is
diagnostic only — it does not survive a reboot.

LED mode persistence is a userdata concern, not a driver default. `S11leds` applies
`/userdata/etc/leds.conf` at boot:

```text
MODE=dim
```

To test persistence, write the file, reboot, then check both the sysfs values *and* the
visual state. A runtime sysfs write is not a persistent config change.

## Driver-safety notes

- **UART bridge**: only one client may hold TCP:8888 at a time. Any change to the accept
  path gets tested three ways — one accepted connection, a second one that replaces the
  first (the old client is dropped, since v1.7), and a clean accept after a client closes.
- **Shared MMIO** (SPI, watchdog, GPIO, UART, Ethernet): prefer regmap or the existing
  subsystem API, and preserve unrelated bits with a masked read-modify-write.
- **DMA on this non-coherent Lexra core**: audit the cache flush/invalidate paths and the
  descriptor ownership transitions explicitly, every time.
- **No unbind/reset experiments on a production gateway.** Even on `.88`, first collect
  carrier state, IRQ counts, sysfs values, kernel log and process health, then get explicit
  approval before unbinding a live device.

## Versioning discipline

- A driver sitting at release candidate `rcN` goes to exactly `rcN + 1`, as defined by the
  current release notes. Don't open a second numbering scheme alongside it — bump the
  in-source version string, the banner, the audit document and the changelog together.
- A user-visible kernel release bump also means checking `LOCALVERSION` (set by
  `build_kernel.sh` from `../VERSION`) and the MOTD / release metadata outside this
  directory.

## Documentation and git handoff

When a driver's behaviour changes, update its `AUDIT.md`, `DESIGN.md` and
`SPECIFICATIONS.md` in the platform (both overlays), and here its test script,
`PERFORMANCE.md` when the figures move, and `../CHANGELOG.md`. Keep audit headers explicit
about which implementation version they describe, versus the historical baseline they were
first written against.

Before a driver change, read that driver's `DESIGN.md`, `SPECIFICATIONS.md` and `AUDIT.md`.
For an *independent* audit, invert that order: read the source, record the findings, and
only then open `AUDIT.md` — reading it first anchors the review on what was already known.

Don't clean up unrelated work in a dirty tree. Review `git status` and the focused diff,
then commit with a Conventional-Commits message. Commit only when explicitly
requested, on the branch the root `CLAUDE.md` names for development.

## When *not* to use this directory's helpers

- For first-time install on a Tuya gateway: see `../35-Migration/`.
- For flashing all four partitions in one shot: top-level
  `../../build_fullflash.sh` + bootloader auto-detect.
- For EFR32 firmware: `../../2-Zigbee-Radio-Silabs-EFR32/`.
