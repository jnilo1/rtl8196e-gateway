# 31-Bootloader — per-edit playbook + internals

Custom open-source replacement for the stock Realtek/Tuya RTL8196E bootloader — current
version **V3.2** (`boot/include/ver.h`, which also pins the build timestamp). The shipped flash images are
`boot-img/<board>/boot.bin` (tracked, one per board — the bootloader carries the board's
DRAM bring-up, so the binary is per-board and resolved from `BOARD=` by all flash tooling
since discussion #140); the long-form writeup is `doc/MEMO_BOOTLOADER.md`. This file is
the per-edit playbook plus the hard-won internals (verified 2026-06-09).

## Features over stock

- **Fully automatic TFTP flashing** — upload a partition image and it self-identifies
  (via Realtek header), writes the correct partition, and reboots. No `FLW` dance.
- **ICMP ping** — responds from the bootloader prompt.
- **UDP:9999 post-flash notification** — sends `OK`/`FAIL` to the TFTP client.
- **Full-flash image support** — auto-detects a 16 MB `fullflash.bin` and writes all four
  partitions in one shot.
- **Reboot-to-bootloader from Linux** — via the `boothold` magic flag, no hardware access.

Two supported upgrade paths: already on custom firmware → fully automated via
`../flash_remote.sh` (SSH + boothold + TFTP, no serial console; needs bootloader V2.1.1+);
from Tuya stock (V1.2 loader) → manual serial-console `FLW` commands, documented in
`../35-Migration/`.

## Build & flash

```bash
./build_bootloader.sh            # build boot-img/lidl/boot.bin + btcode/build-ramtest/test.bin
BOARD=<board> ./build_bootloader.sh   # build into boot-img/<board>/boot.bin
./build_bootloader.sh clean
./tests/run_host_tests.sh        # native unit test of boot/include/checks.h (no hardware)
./tests/loc.sh [tree]           # lines of code per category, comments excluded
CONFIRM=y ./flash_bootloader.sh  # flash BOARD's (default lidl) pre-built (bootmode required)
```

Stage-2 compiles with `-Wall -Wextra` and a set of `-Werror=` promotions (return
type, parentheses, uninitialised, fall-through, unused…): a new warning fails the
build, keep it at zero. Every stage-2 change is validated from RAM first
(`doc/TESTING.md`: `AUTOBURN 0`, `LOADADDR 80100000`, tftp put `test.bin`,
`J 80100000`); the RAM-test build adds two probe symbols listed in
`boot/build-ramtest/boot.nm`: `g_flash_verify_poison` (EW it to 1 to make the
next flash read-back fail on purpose) and `g_spurious_irq` (must stay 0).

The build needs the Lexra/musl toolchain (`../../x-tools/mips-lexra-linux-musl/`) and the
Realtek tools `cvimg` + `lzma` (`../../1-Build-Environment/11-realtek-tools/bin/`).

The loader is freestanding and owns every header it uses (`boot/include/`; the inherited
`asm/` and `linux/` directories are gone since 2026-09-12): `boot_asm.h` (CPU: CP0,
CCTL, o32 names, the exception frame — also included by `btcode/start.S` and `piggy.S`),
`boot_soc.h` (register map, asm-safe, then the C accessors under `!__ASSEMBLER__`),
`boot_irq.h` (`cli`/`sti`, `irqaction`), `boot_common.h` (gcc's `<stdint.h>`/`<stddef.h>`
— under `-ffreestanding` these are `stdint-gcc.h`, never the sysroot's, and
`build_bootloader.sh` fails on any sysroot path in the `-MD` dependency files),
`stdlib.h` (what `libc.c`/`calloc.c` provide); on the network side `swcore_regs.h` (the
switch registers the loader addresses, kernel-driver style: nothing that is not
used), `swcore.h` (API of `swCore.c`/`swNic.c`/`swTable.c` and the two table entry
layouts) and `boot_net.h` (frame formats and the `net/eth.c` + `net/tftpd.c` API) —
504 lines for what was 3,516 in eleven inherited files. A header change meant to be inert is
proved by rebuilding both boards (images byte-identical) and by
`tests/preproc_diff.py <build-log> <HEAD worktree> .`, which lists every preprocessed
line that changed form — binary identity alone is not a proof (an emptied `sgidefs.h`
once kept the binary through 100 redefinition warnings), zero warnings is part of it.
A stage-2 change that does alter the image is validated from RAM on the bench
(`bench.py hold`, `bench.py load test.bin`, then the paths touched): do not arm the
watchdog before `J` for a normal run — nothing in stage-2 disarms it and it fires during
the banner; and the TFTP upload size the loader prints is hex.

## Boot flow — three stages, two source trees

`btcode/` holds stage-1 + the decompressor; `boot/` is the separate stage-2 source tree.

1. **Stage-1 — `btcode/start.S`** (linked at `0xbfc00000` by `ld.script`, runs XIP from flash).
   Clears status, applies the RTL8196E SoC patch, `uart_show` (UART0 38400 8N1 + "Booting..."),
   power-mgmt (MPMR), **DDR controller config (inline, hard-coded)**, `DDR_Auto_Calibration` (DQS
   sweep), cache flush, copies the embedded `.initrd` (= `piggy.bin`) to `BOOT_ADDR` (`0x80100000`),
   and jumps there.
2. **Decompressor — `btcode/piggy.S` + `bootload.c`** (linked at `0x80100000` by `piggy.script`).
   `boot_entry` (in `bootload.c`) is **only** an LZMA decompressor — it inflates the embedded
   `boot.img.gz` (= compressed stage-2) to `DECOMP_ADDR` (`0x80400000`) and jumps. **No DRAM code.**
3. **Stage-2 — `boot/`** (→ `boot/build/boot.out`): the interactive bootloader (FLW, TFTP, ICMP,
   UDP:9999, console; `B_VERSION` in `boot/include/ver.h`). Runs from RAM at `0x80400000`; DRAM is
   already up, configured by stage-1.

Build pipeline:
```
boot/  → boot.out → (objcopy) boot.img → (lzma) boot.img.gz
piggy.o + bootload.o + LzmaDecode.o + boot.img.gz → piggy.elf → piggy.bin
start.S (+ .initrd=piggy.bin) → start.o → boot.elf (ld.script) → boot → (cvimg) boot.bin
```
`build_bootloader.sh` builds production into `boot/build/` + `btcode/build/` and copies
`btcode/build/boot.bin` → `boot-img/<board>/boot.bin`, then builds the *ramtest* variant
into the separate `boot/build-ramtest/` + `btcode/build-ramtest/` (since V3.1 — before
that the two variants shared `build/` and the `boot.bin` left on disk was the ramtest one).

## Stage-2 internals worth knowing before editing (V3.2)

- **Nothing network-related runs in interrupt context.** The switch ISR only acks
  `CPUIISR`; `eth_poll()` drains the RX ring from the main loop, called by
  `serial_inc()` while it waits for a keystroke (`g_uart_idle` hook set by
  `goToDownMode()`). The TFTP server, the auto-flash and the multi-minute flash
  writes therefore run with interrupts enabled and the timer tick alive, on the one
  8 KiB stack, with no VLA (`flash.c` keeps two static 4 KiB sector buffers).
  Consequence for the descriptor run-out: its status is level-triggered, so the ISR
  must never leave its mask armed — the loader keeps `PKTHDR/MBUF_DESC_RUNOUT_IE`
  masked at all times, `swNic_receive()` only counts and clears the status
  (`g_rx_runout`), and `eth_poll()` rebuilds both rings (`swNic_rx_resync()`,
  `g_rx_resync`) when run-out stays asserted across idle polls. Arming that mask once
  froze the loader in an interrupt storm on a 16 MiB RAM upload (2026-09-13); the same
  is why any level source acked from the main loop must clear its status before it is
  ever re-enabled, or the CPU commits an exception that finds nothing pending. Such
  spurious interrupts are counted in `g_spurious_irq` and ignored.
- **Flash writes are verified.** `spi_flw_image()` (the only write entry point) erases
  by 64 KiB block where aligned, 4 KiB sector elsewhere, programs by page, reads every
  unit back and returns 0 on the first mismatch; callers print `Flash Write Failed!`
  and the UDP:9999 notification carries `FAIL`. Writes are refused unless the JEDEC
  capacity byte says 16 MiB. Bench figures (Lidl, V3.1 from RAM): 1.44 MiB kernel
  erased + programmed + verified in 8.7 s; 64 KiB block in ~2 s; PIO read 6.3 MB/s.
- **Raw fullflash order**: `0x20000..end` first, then `0..0x20000`, after the kernel
  `cs6c` checksum in the buffer has been verified — the no-bootloader window is the
  two-block write at the end, not the whole transfer. Since S3.2 the image also
  carries a 16-byte CRC trailer at `0x1FFF0` (`lib/fullflash_crc.sh` writes it,
  `checks.h` parses it, `crc32.c` checks 16 MiB in 770 ms). The trailer is
  mandatory: no trailer (all-`0xFF`), foreign bytes or a CRC mismatch and the upload
  is refused before the first erase (`fullflash_crc_ok()` in `net/tftpd.c`), so an
  image built or backed up before V3.1 must be signed with `lib/fullflash_crc.sh
  write` first. Validate the raw path **from the flashed loader**: a 16 MiB upload
  into a RAM-loaded `test.bin` hangs it (see `doc/TESTING.md`).
- **A TFTP transfer is bound to its client and dropped when idle.** Since V3.1 it
  belongs to the MAC, IPv4 address and UDP port that opened it (`tftp_peer_matches`):
  no other client can advance or abort it. Since V3.2 a new RRQ/WRQ drops a transfer
  that has been idle for `TFTP_IDLE_JIFFIES` (15 s without DATA or ACK) in
  `kick_tftpd()`, keeping the length of a dropped download; on V3.1 an interrupted
  client locked the server until a power cycle. Only the peer's own WRQ retransmit
  before block 1 may restart the idle clock. Checked from RAM by `tests/tftp_idle.py`
  (`doc/TESTING.md`). The host tools also send every upload from one port
  (`TFTP_SRC_PORT` in `lib/flash_tftp.sh`), which is what lets them recover on V3.1.
- **Every bound check is a pure function in `boot/include/checks.h`** (kernel header
  from flash, TFTP lengths, RAM window, auto-flash header), unit-tested on the host by
  `tests/run_host_tests.sh`. Add new checks there, never inline, so the negative
  cases (a header pointing into the loader…) stay testable without a board.
- **`fatal(why)`** replaces every former infinite loop: prints, pauses, clears the
  boothold hand-off, watchdog reset. `ASSERT_CSP` and the unhandled-exception path
  use it.
- **`swCore_quiesce()`** is the one switch-stop sequence (DMA off, core reset, PHY
  off) shared by the kernel hand-off, `autoreboot()` and the `J` command.
- Deliberately **not** done, see `doc/AUDIT.md` status table (every `btcode/` item of
  the audit — S12, C1, E6 — is done, stage-1 being flash-only validated):
  the MDIO 10 ms delay (E4, tried: polling the busy bit hangs the controller).
- **Stage-1 failures are reported (S12)**: `DDR calibration: no DQS window` when the
  DQS sweep finds nothing (then the historical centre is still applied — a halt could
  brick a Lidl on a false positive), `LZMA: ...` then a halt in the decompressor.
  Never validate a
  stage-1 change with a build that alters the effective DRAM configuration
  (`DDR_TEST_EXPECT`): the bench box's real DQS centre is 10, the forced one is 16.
  To leave a RAM-test halt without a power-cycle: `EW B800311C 00A20000` before `J`.

## DRAM bring-up — it's ALL in `start.S` (don't trust folklore)

The shipped bootloader configures DRAM **only** in stage-1 `start.S`, plus the
`DDR_Auto_Calibration` DQS routine. Nothing overwrites the two config values, and since the
`BOARD=` mechanism they live in **`boards/<board>/board.h`** (default `lidl`, selected by
`BOARD=<board> ./build_bootloader.sh`) — **editing the board header is the lever**:

| Register write | `start.S` target | `board.h` macro | lidl value |
|---|---|---|---|
| `0xB8001004` | `DDR_TIMING_REG` | `BOARD_DDR_REG_1004` | `0x54480000` |
| `0xB8001008` | `DDR_CFG_REG` | `BOARD_DDR_REG_1008` | `0x90E36920` |

The macros are deliberately named by **register address**: the pre-BOARD names
(`DDR_TIMING_VAL` @0x1004, `DDR1_32MB_193MHZ` @0x1008) were **swapped** vs the usual DCR/DTR
convention and misled DRAM debugging twice. To retarget DRAM (a board with different RAM), create
`boards/<board>/board.h` with the controller values the target RAM wants — nothing overwrites
them. (Confirmed on the Sengled G4 port: this edit reaches the running config.) `board.h` also
carries `BOARD_DRAM_TOP_KSEG1`, which places the boothold flag page (top − 0x2000) — it must match
the board DTS `boothold` reserved-memory node; see `boards/README.md`.

**The hardware strap does NOT drive DRAM config.** `SYS_HW_STRAP` (`0xb8000008`, `devmem
0x18000008`) is *not* a lever here. The only code that decoded it (`Calc_Dram_Size` /
`LookUp_MemTimingTable`) lived in `start_c.c`, which was **dead code, never linked** (removed in
commit `5d8ae46`). `start.h` re-uses `0xB8000008` only as `SYS_PATCH_REG` (SoC patch bit 19). Do
**not** re-introduce the "the loader reads the strap / probes DRAM size at runtime" assumption — it
does neither.

**Linux's RAM size is separate** from the controller: it comes from the DTS `memory@0` node
(hard-coded 32 MiB in rtl8196e-linux's `kernel/files-<line>/arch/mips/boot/dts/realtek/rtl8196e.dts`
+ `rtl819x.dtsi`). To change what *Linux* sees, edit the DTS (`0x02000000` → `0x04000000` for 64 MiB)
— independent of the bootloader.

### Why `start_c.c` was dead code (removed)
`start_c.c` (867 lines: the strap read, `Calc_Dram_Size`, `LookUp_MemTimingTable`, a `printf`,
`RescueMode`…) was vestigial **Realtek-2012-SDK** C from an incomplete cleanup: the DRAM bring-up
was reimplemented in `start.S` assembly and the old C path was left behind. It was compiled to
`start_c.o` but **never linked** — the Makefile links `$<` = `start.o` only, and the final
`boot.elf` `system.map` has zero `start_c` symbols. Removed in `5d8ae46`; it had misled DRAM
debugging twice before we traced it.

## The build is reproducible — `md5(rebuilt) == md5(committed)` is the check

Same source ⇒ same `boot.bin` — rebuild + recommit is safe and expected after a source
change. To verify a source change is inert, or to confirm a shipped binary, just rebuild
and compare md5 — every committed `31-Bootloader/boot-img/<board>/boot.bin` is regenerable
bit-for-bit (per board: rebuild with the matching `BOARD=`).

`BOOT_CODE_TIME` is a committed constant in `boot/include/ver.h` — the build moment of the
current `B_VERSION`, `YYYY.MM.DD-HH:MM+TZ` — bumped together with `B_VERSION` only when the
bootloader is rebuilt for a release. Never derive it from `$(shell date …)`: the timestamp lands
in the stage-2 `.rodata` banner, one changed minute-digit propagates through LZMA into a ~2 KB
tail diff in `boot.bin`, and builds within the same minute still match, so the drift looks
intermittent. `BOOT_CODE_TIME_OVERRIDE` in `boot/Makefile` is for experiments only.

Fallback for isolating a btcode/stage-1 change while stage-2 legitimately churns: build stage-2
once, **freeze `boot/build/boot.out`**, rebuild btcode only before/after, and compare `system.map`
+ `boot.bin`. No longer required now that the whole build is deterministic, but still handy.
