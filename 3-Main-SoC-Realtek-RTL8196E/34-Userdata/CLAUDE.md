# 34-Userdata — JFFS2 overlay (apps + persistent config)

Persistent, writable 12 MB JFFS2 partition mounted at `/userdata`. The on-device tree is
packaged from `skeleton/`; app sources live in per-app subdirectories here, each with a
`build_<app>.sh` that cross-compiles with the Lexra musl toolchain and installs into
`skeleton/`.

## Build & flash

```bash
./build_userdata.sh                 # full build (cross-compile apps + JFFS2 image)
./build_userdata.sh --jffs2-only    # repackage JFFS2 only (binaries already built)
NET_MODE=static CONFIRM=y ./flash_userdata.sh   # non-interactive (bootloader mode)
```

`flash_userdata.sh` env vars (an agent has no TTY — always set `CONFIRM=y`):

| Var | Meaning | Default |
|---|---|---|
| `NET_MODE` | `static` or `dhcp` — skips the network prompt | (interactive) |
| `IPADDR` / `NETMASK` / `GATEWAY` | static network config | resolved by `lib/gwconf.sh` (see below) |
| `CONFIRM` | `y` skips the "Proceed?" prompt | (interactive) |
| `TRIES` / `PORT` / `SLEEP_BETWEEN` | ARP-probe tuning | `10` / `69` / `0.2` |

`lib/gwconf.sh` resolves the addresses, in order:
the env var above, then `gateway.env` at the repo root, then `.gateway-state` (what the
last install wrote), then a value derived from the LAN of the machine running the script
(its netmask, its default route, host part 88 for the gateway and 6 for the bootloader),
and only then the historic constants. The chosen config is written back to
`.gateway-state`, so a re-install proposes the same address and the other host-side tools
find the box with no argument. The script also writes `etc/eth0.bak` — the device's
DHCP-failure fallback, generated in the installed subnet, **not** preserved across
installs.

**A bare userdata flash wipes the live config** — Thread dataset, dropbear host keys,
`authorized_keys`. To update a deployed gateway prefer `flash_install_rtl8196e.sh` (repo
root, preserves config) or edit files in place over SSH. After a skeleton change, just
`scp` the file to the device to iterate — `flash_install`/`flash_remote` regenerate
`userdata.bin` themselves, no manual rebuild needed.

## Layout on the device

- **`/userdata/etc/`** — `passwd`, `group`, `hostname`, `dropbear/` host keys, `profile`.
  The rootfs `/etc/*` entries are symlinks into here, so config survives rootfs upgrades.
- **Init scripts** (`/userdata/etc/init.d/`):
  - `S05syslog`, `S10network`, `S11leds`, `S15hostname`, `S20time`
  - `S25watchdog` — hardware watchdog arming
  - `S26panicrec` — extracts the post-reset panic record to `/userdata/panic/`
  - `S30dropbear` — SSH
  - `S40button` — front-panel button daemon
  - `S50uart_bridge` — arms the in-kernel UART↔TCP bridge (Zigbee path, skipped when
    `MODE = otbr`); writes `baud`, `bind_addr`, `enable` to the bridge sysfs — the
    flow-control default comes from the devicetree, not from this script
  - `S70otbr` — Thread Border Router (when `MODE = otbr`); runs `otbr-agent`
    under the `keepalive` supervisor and the `otbr-led` status LED script
    unsupervised in the background (only the LED depends on it). Radio
    setup lives in the agent's own arguments (`-d 4` is also the OpenThread log
    level, `tx-power=4` in the radio URL gives +3 dBm) — nothing tunes it after
    the start, and nothing cycles the SRP server
    — `otbr-agent` keeps its settings directly in `/userdata/thread` (JFFS2).
    Never put a tmpfs copy or a restore-from-older-copy step back in front of
    it: OpenThread stores its frame counters 1000 ahead and trusts them at the
    next start, so stale settings mean reused counters and forgotten children
  - `S80netwatch` — reboots + records a box isolated on a live link; **OFF by
    default** (`ENABLED=1` in `/userdata/etc/netwatch.conf` arms it)
  - `S90checkpasswd` — warn if the default password is still set

  **Anything matching `S??*` in this directory is executed at boot.** The
  rootfs `rcS` runs `for i in /userdata/etc/init.d/S??*`, so the glob catches
  suffixed copies too — `S05syslog.bak`, `S10network.orig`, `S70otbr.old` all
  run as init scripts. Leaving a backup next to the original silently starts a
  second daemon; when both bind the same resource the *later* name wins, so
  the box boots with the old behaviour and the edited script looks ineffective.
  Park backups outside the directory (`/userdata/etc/`) or prefix them so the
  glob misses them.
- **Apps** in `skeleton/usr/bin/`: `otbr-agent`, `ot-ctl`, `nano` (+ `vi` symlink), `boothold`.
- **Apps** in `skeleton/usr/sbin/`: `s40button`, `recover_efr32` (shell helper to nRST +
  restart otbr-agent), `keepalive`, `otbr-led` (shell, status LED of the border
  router), `linkwatch`.

## App sources in this directory

- **`boothold/`** — tiny helper that sets a RAM magic flag and reboots, so the bootloader
  stops at its prompt on next boot. This is the mechanism that lets `flash_remote.sh` do
  everything over SSH without touching the serial header.
- **`s40button/`** — front-panel button daemon. Static C, ~112 KB; v2 reads the button through the GPIO cdev
  (`/dev/gpiochip0`, uAPI v2 ioctls, no libgpiod) — line found by DTS name
  `reset-button`, fallback line 9, `-p <line>` override — 100 ms poll, 5 s long-press →
  `recover_efr32 -q`.
- **`keepalive/`** — minimal C process supervisor: runs one child, restarts it with
  capped exponential backoff, forwards SIGTERM/SIGINT and exits without restarting so
  `S70otbr stop` works cleanly. C earns its place for a supervisor — no fork/exec per
  cycle, no shell to reap. Long-lived busybox-ash loops are safe on this platform: the
  SIGSEGV/SIGILL they once took came from a kernel TLB-flush bug (`fac8bbf`), so don't
  cite ash instability as a reason to write new code in C.
- **`linkwatch/`** — tiny C daemon that re-triggers DHCP on link-up. Polls
  `/sys/class/net/eth0/carrier`; on a 0→1 transition pokes udhcpc (SIGUSR2 release +
  SIGUSR1 discover) so the gateway re-acquires a lease after being moved to a different
  subnet (issue #132). Started by `S10network` in the **DHCP branch only** (the static-IP
  path never starts it, so it is DHCP-mode-only by construction); pidfile
  `/var/run/linkwatch.pid`.
- **`netwatch/`** — C daemon closing the hole the hardware watchdog cannot see: a
  box whose userspace is alive (so `/sbin/watchdog` keeps feeding the chip) but
  whose network path is dead never resets itself, and the human power-cycle that
  ends the outage is also what destroys the evidence — it clears the watchdog
  reset-reason latch and wipes the reserved-DRAM panic record before
  `S26panicrec` can persist it. netwatch ICMP-probes targets and, after a long
  continuous failure **with carrier still up**, writes a snapshot to
  `/userdata/netwatch/incidents.log` (JFFS2 — survives the power cycle) and
  reboots via `/sbin/reboot`, never `reboot(2)`: only the init path reaches
  `S10network stop` → `ip link set eth0 down` → `ndo_stop`, which clears
  `TXCMD|RXCMD` in CPUICR and stops the CPU-port DMA engine. Scope matters here:
  that is **one** of the three steps the bootloader does before its own resets —
  it also hard-resets the switch core (what aborts an already-armed transfer) and
  holds the PHYs off. The driver does neither, and there is no `.shutdown` hook,
  so `machine_restart` adds nothing. Not a full quiesce; strictly more than
  `reboot(2)`, which leaves the engine armed, as a watchdog timeout does.
  Reboot budget persisted in
  `/userdata`, **fails closed**. OFF by default. Two bench-taught facts live in
  the source: the failure window must measure elapsed time, not probe rounds
  (rounds silently stretch it by the probe wait); and the driver only reports
  `watchdog timeout` when `WDIND` is set, a bit that does not survive the reset
  it flags — so a netwatch reboot, a power cycle and a genuine watchdog bite
  all read `power-on / pin reset`. Only a panic record proves a watchdog
  recovery.
- **`nano/`**, **`ot-br-posix/`** — cross-compiled third-party apps.
- **`ethtool/`**, **`iperf3/`** — opportunistic net/perf tools; not always present in the
  shipped image.
