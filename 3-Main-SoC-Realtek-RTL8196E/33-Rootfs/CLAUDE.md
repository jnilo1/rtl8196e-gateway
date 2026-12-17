# 33-Rootfs — SquashFS + BusyBox + Dropbear

Read-only SquashFS root filesystem for the RTL8196E, ~500 KB compressed. Built by
`./build_rootfs.sh`, cross-compiling with the Lexra musl toolchain built by
`../../1-Build-Environment/build_toolchain.sh` from the platform's recipe (auto-detected under `../../x-tools/`;
same toolchain OpenWrt would use for this target — we just provide our own).

## What's inside

- **C library**: musl.
- **BusyBox**: a **minimal** applet set — `busybox/busybox.config` is the source of
  truth; run `busybox --list` on the device for the live truth.
- **Dropbear**: SSH server on **port 22** with native SCP support — plain `scp` works
  out of the box (use `scp -O` from recent OpenSSH clients; Dropbear has no SFTP).
- Cross-compiled payloads here: BusyBox and Dropbear. The apps (`otbr-agent` /
  `ot-ctl`, `nano`, `boothold`, the C daemons) live in the userdata skeleton — see
  `../34-Userdata/CLAUDE.md`. The UART↔TCP bridge is in-kernel — no userspace binary to
  build. Perf/net tools (`iperf`, `iproute2`, `ethtool`) are built opportunistically when
  needed — don't assume they're in the image; check the skeleton before depending on one.
- **Budget**: 32 MB RAM / 16 MB flash. Every binary pulled in has to justify its footprint.

Persistent configuration does **not** live here: the rootfs `/etc/*` entries are
symlinks into `/userdata/etc/` (see `../34-Userdata/CLAUDE.md`), so config survives
rootfs upgrades.

## Build & flash

```bash
./build_rootfs.sh
CONFIRM=y ./flash_rootfs.sh        # bootloader mode required
../flash_remote.sh -y rootfs       # or SSH-only, from a running gateway
```

## Gotcha: minimal BusyBox applet set — verify before scripting

The image ships only the applets enabled in `busybox/busybox.config`. Notable absences:
**no `tr`, `sort`, `find`, `du`, `vi`, `pkill`, `tee`, `diff`, `bc`, `fold`, `less`,
`more`, `ifconfig`**. Common substitutes:

- `tr -d X` → `sed 's/X//g'` (or `IFS` splitting instead of `tr '.' ' '`)
- `find` → `ls` + `grep` recursion via shell
- `pkill foo` → `kill $(pgrep -f foo)`
- `ifconfig` → `ip addr` / `ip link`

Always sanity-check a command pipeline against the applet list before deploying to the
gateway. (`/userdata/usr/bin` does ship `nano` with a `vi` symlink for interactive edits.)
