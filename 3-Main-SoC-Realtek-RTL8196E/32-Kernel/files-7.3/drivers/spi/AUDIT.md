# spi-rtl819x — cumulative security and performance audit

> **Cumulative audit ledger.** The current-state table and the §4 registry are
> authoritative. Closed passes are summarized; their full text is in the git
> history of this file.

| Current state | Authoritative value |
|---|---|
| **Current implementation** | `spi-rtl819x` v1.3 |
| **Audited code** | driver 1.2 (`DRV_VERSION` in `spi-rtl819x.c`) |
| **Last audit pass** | 2026-07-30 — A2, independent static security/performance audit |
| **Last fully audited baseline** | v1.2 |
| **Post-baseline changes** | v1.3 adds the NOR wear statistics (`DESIGN.md` §7): an accounting wrapper in front of the unchanged transfer engine and three read-only sysfs files. Not covered by an independent audit pass |
| **Validation state** | v1.3 (W1, 2026-12-04): full builds and `W=1` on both lines, `checkpatch --strict` clean, storage gate passed on the bench gateway, counters checked against raw flash dumps, paired throughput bench against the shipped v4.8.1 image — see the ledger. Earlier: target smoke for v1.2 (V1); full storage gate for v1.1 (A1) |
| **Maintained kernels** | Linux 6.18 and 7.3, identical source |
| **Current finding registry** | §4 |
| **Scope** | driver, SPI-core contracts, Kconfig/Makefile, DT controller/NOR consumer and storage integrity |
| **Companion** | `DESIGN.md` |

## Audit-pass ledger

| Pass | Date | Baseline | Result | Validation |
|---|---|---|---|---|
| A1 | 2026-06-12 | unversioned → v1.1 | SPI-001…008 found; SPI-S01…S04 implemented | build plus full storage gate on the bench gateway: passed |
| A2 | 2026-07-30 | v1.1 → v1.2 | SPI-006/009 fixed (SPI-S05/S06); effective speed reporting added (SPI-P01, partial); SPI-010 deferred | static/core review and build |
| V1 | 2026-07-30 | v1.2 | no code change; boot, stable MTD hashes and small JFFS2 readback confirmed | target smoke |
| P1 | 2026-07-30 | v1.2 | v1.2 ported unchanged to the second kernel line (then 7.1) | full image and targeted `W=1` object builds |
| W1 | 2026-12-04 | v1.2 → v1.3 | NOR wear statistics added; no finding raised or closed, not an audit pass | builds, storage gate, counter cross-check and paired bench — detailed below |

### W1 validation (2026-12-04, bench gateway, lidl, 6.18.66 unless stated)

- **Builds.** lidl images of both lines, no warning; targeted `W=1` object
  build clean on both; `checkpatch.pl --strict` on the diff: 0 errors, 0
  warnings, 0 checks.
- **No code moved (6.18).** `System.map` against the v4.8.1 build: all 14,215
  symbols between `__hot_text_start` and `_etext` at the same address, `_etext`
  unchanged; the 520 bytes of new code sit in `.text.unlikely`, which had 980
  bytes of room. On 7.3.7 that region had 232 bytes, so the main text moves as
  one piece by 4,096 bytes. About 1,800 data symbols move by 64 to 280 bytes on
  both lines.
- **Storage gate.** Boot from the squashfs rootfs through v1.3; md5 of
  `boot+cfg` and `rootfs` identical before the flash, after it and after the
  stress; a 4 MiB then a 3 MiB random file written to JFFS2, page cache
  dropped, re-read byte-identical.
- **Counters against a known load.** 60 rewrites of a 285-byte settings file
  with OpenThread's write pattern: 2 erases and 148,712 bytes programmed, i.e.
  2,479 bytes per rewrite (2,152 bytes of new JFFS2 nodes plus 27 obsolete
  marks of 12 bytes). A 4 MiB file written then deleted: 64 erases, 4,282,934
  bytes programmed. The per-block table summed to the total at every reading;
  no block outside the JFFS2 partition was counted.
- **Counters against the flash itself.** The partition was dumped raw with a
  3 MiB file on it, the file deleted, and the partition dumped again: 48 erases
  counted on 48 blocks, and the blocks in which a bit went from 0 to 1 between
  the dumps were the same 48, with none missing either way.
- **Throughput.** Paired against the shipped v4.8.1 image with
  `scripts/imem/confirm_candidates.sh`: 12 rounds, each flashing both images
  in an order reversed from one round to the next, 3 × 20 s of iperf3 each way
  per point. Candidate minus v4.8.1: TX −0.23 Mbit/s (95 % interval −1.08 to
  +0.61), RX +0.11 Mbit/s (−0.14 to +0.36); medians 83.35 against 83.55 TX and
  93.6 against 93.6 RX; no retransmission and no hard error counter on any of
  the 24 points. No measurable difference. The script prints `REJECTED`: its
  rule is the I-MEM one, which asks a candidate to prove a gain of 0.7 Mbit/s,
  and this change claims none.
- **7.3.7.** The lidl image boots through v1.3 without a kernel warning; a
  4 MiB random file re-read byte-identical from JFFS2, 63 erases counted, all
  inside the JFFS2 partition, `boot+cfg` and `rootfs` md5 unchanged. Same paired
  bench against the shipped v4.8.1 7.3 image: TX −0.27 Mbit/s (95 % interval
  −0.82 to +0.27), RX −0.57 Mbit/s (−0.94 to −0.21); medians 85.55 against 85.6
  TX and 92.6 against 93.1 RX; no retransmission, no hard error counter. TX is
  unchanged; RX loses about half a Mbit/s, a difference the interval separates
  from zero. This is the line whose main text moves by 4,096 bytes.
- **Not done.** No sengled build, no unbind test.

The driver is adapted from Weijie Gao's out-of-tree RTL819x SPI driver
(`MODULE_AUTHOR` preserved). Its register semantics (READY written alongside
CS, DATA-register-triggered transfers) are vendor lore validated empirically —
every JFFS2 mount and flash backup exercises them — not datasheet facts.

This is a **storage-path driver**: it carries the 16 MB GD25Q127C NOR holding
all four partitions. A behavioural change is validated with a full boot +
JFFS2 stress + `backup_gateway.sh` byte-compare, not just a smoke test.

---

## 1. Security review

### 1.1 Attack surface

None direct or remote. The controller is reached through the SPI core from
`jedec,spi-nor`/mtd; raw MTD access is governed by device-node permissions.
The DT marks `boot+cfg` `read-only`, enforced by the mtd core. Filesystem and
MTD requests influence addresses and lengths, but buffers and SPI messages are
built by kernel callers. There is no spidev consumer (`CONFIG_SPI_SPIDEV=n`),
DMA or interrupt handler, so the review is chiefly about transfer correctness
and storage integrity.

### 1.2 Verified properties

- **Bounded waits.** Every transfer polls `READY` through
  `readl_poll_timeout` (1 µs poll, 10 ms cap); a wedged controller yields
  `-ETIMEDOUT` up the mtd stack instead of a hang.
- **Big-endian data path.** The `READ/WRITE_BYTE_ORDER` config bits are set
  under `CONFIG_CPU_BIG_ENDIAN`, with partial-word shift helpers for 1-byte
  accesses; every boot (squashfs rootfs, JFFS2 userdata) exercises it.
- **Alignment.** `rtk_read`/`rtk_write` drain leading unaligned bytes, then move
  4-byte words, then the tail — correct on a core without `lwl`/`lwr`.
- **Serialization.** The SPI core's message queue guarantees one in-flight
  transfer per controller; `ioc_base` is only touched inside that pipeline, so
  `set_cs`/`transfer_one` need no lock.
- **Lifecycle.** The only non-devm state transition (`clk_prepare_enable`) is
  undone by the quiesce devm action registered before the controller; see
  SPI-006 for the ordering.

**Verdict:** no remotely exploitable or memory-safety flaw. The byte loops are
bounded by kernel-owned lengths and all MMIO waits time out. A2 found one
medium storage-integrity lifecycle issue (SPI-006) and one dormant CS-polarity
contract bug (SPI-009), both fixed in v1.2.

---

## 2. Findings

### A1 findings (fixed in v1.1)

- **SPI-001 (low, dormant).** Deselecting CS0 wrote `RTK_SPI_CS_0_HIGH` only,
  actively driving CS1 low (asserted) while the bus idled. Harmless on the
  Lidl board (nothing listens on CS1), wrong for a second device. Fixed by
  SPI-S01: deselect parks `RTK_SPI_CS_ALL_HIGH`.
- **SPI-002 (low, dormant).** `SPI_CPOL | SPI_CPHA` were advertised though no
  register depends on `spi->mode`; the hardware runs mode 0. Fixed by SPI-S02.
- **SPI-003 (low, dormant).** 16/24/32 bpw were advertised though
  `transfer_one` is a byte stream. Fixed by SPI-S02
  (`bits_per_word_mask = SPI_BPW_MASK(8)`).
- **SPI-004 (info).** A request below parent/16 (12.5 MHz at 200 MHz) fell back
  to ÷16, above the requested ceiling, silently. v1.1 publishes
  `min_speed_hz = parent/16`, so the SPI core's `__spi_validate()` rejects any
  lower `xfer->speed_hz` before `transfer_one`; the driver's `dev_warn_once`
  branch is only a defensive fallback. The flash runs at 25 MHz (÷8, exact).
- **SPI-005 (hygiene).** French comments; translated (SPI-S03).
- **SPI-007 (info).** No version identity; `MODULE_VERSION` and probe banner
  added (SPI-S03).
- **SPI-008 (info).** An in-driver full-duplex check returned `-EPERM` although
  the core already rejects full duplex for `SPI_CONTROLLER_HALF_DUPLEX`
  controllers; dropped (SPI-S04).

A1 storage gate (2026-06-12, bench gateway, v1.1): passed — squashfs boot
through the new driver; `boot+cfg` and `rootfs` mtdblock md5s byte-identical
to the pre-change baseline before flash, after flash and after stress; 4 MB of
random data written to JFFS2, page cache dropped, re-read byte-identical. This
covers normal runtime I/O; it does not exercise unbind or active-high CS.

### A2 findings (2026-07-30, independent static re-audit of v1.1)

The pass audited the source, Kconfig/Makefile, DT consumer and SPI-core
contracts before reading this document; no kernel was built or flashed for it.

- **SPI-006 (medium, storage integrity; fixed v1.2).** v1.1 parked CS and
  disabled the clock in its remove callback, but the devm controller
  unregister — which removes children and stops the message pump — runs after
  that callback. An administrative unbind during MTD activity could therefore
  force CS high mid-frame or gate the clock mid program/erase: I/O errors or a
  corrupted flash operation. Exposure was limited (`CONFIG_SPI_RTL819X=y`, no
  normal unbind), but the device is the sole boot/rootfs store.
  **Resolution (SPI-S05):** `realtek_spi_quiesce()` is registered with
  `devm_add_action_or_reset()` immediately before
  `devm_spi_register_controller()`. Devres LIFO therefore unregisters the
  controller and drains its queue first, then the quiesce action parks CS and
  disables the clock. The driver no longer has a remove callback; the quiesce
  body is idempotent (`quiesced` flag); `shutdown()` calls it directly, which
  is safe because device shutdown orders children before the controller.
- **SPI-009 (low, dormant; fixed v1.2).** `SPI_CS_HIGH` was double-inverted:
  the SPI core's `spi_set_cs()` already applies the mode polarity before
  calling the controller callback, and `realtek_spi_set_cs()` inverted again,
  so an active-high device would be driven with the active-low pattern.
  **Resolution (SPI-S06):** only mode 0 with active-low CS is advertised
  (`mode_bits = 0`) and the extra inversion was removed; active-high devices now
  fail setup. Supporting them would require per-line idle-polarity tracking and
  electrical validation of both CS lines.
- **SPI-010 (info, open / platform-dormant).** No `dev_pm_ops`: CONFIG/CONTROL
  and the optional clock are assumed to survive the bound lifetime, which holds
  on this gateway (no supported suspend). Add suspend/resume only together with
  a real platform power-state test.
- **SPI-P01 (info, partial v1.2).** `xfer->effective_speed_hz` now reports
  `parent_rate / divisor`, correcting the SPI-core contract without changing
  the programmed clock. Caching the CONFIG write for consecutive same-speed
  transfers stays deferred: it changes MMIO behaviour for negligible expected
  gain and needs an on-target measurement.

Performance: the block is a polled 4-byte shift register with no documented
FIFO, DMA or IRQ; at 25 MHz the wire ceiling is 3.125 MB/s and every four data
bytes cost one DATA MMIO plus at least one READY read. Buffer loops are linear
and each wait is capped at 10 ms.

---

## 3. Simplification items and rejections

| ID | Change | Outcome |
|---|---|---|
| SPI-S01 | deselect → `CS_ALL_HIGH` in both `set_cs` branches | implemented v1.1 (SPI-001) |
| SPI-S02 | narrow `mode_bits` and `bits_per_word_mask = SPI_BPW_MASK(8)` | implemented v1.1 (SPI-002/003); v1.1 still advertised `SPI_CS_HIGH`, withdrawn by SPI-S06 |
| SPI-S03 | English comments, `MODULE_VERSION`, `IS_ALIGNED()` | implemented v1.1 (SPI-005/007) |
| SPI-S04 | drop the dead full-duplex check | implemented v1.1 (SPI-008) |
| SPI-S05 | devm-ordered quiesce after controller unregister | implemented v1.2 (SPI-006) |
| SPI-S06 | stop advertising `SPI_CS_HIGH`, remove the second inversion | implemented v1.2 (SPI-009) |

Considered and rejected:

- **Direct word access in the aligned loops.** `get/put_unaligned` after the
  alignment prologue is pessimistic, but tens of ns per word vanish against
  ~1.3 µs of 25 MHz wire time; not worth a storage re-validation.
- **`spi-mem` conversion.** Nothing to accelerate on a plain shift register;
  large churn on the most corruption-sensitive path for unmeasured benefit.
- **Interrupt-driven transfers.** No evidence of a usable IRQ; a 1 µs poll suits
  a single-purpose flash bus.
- **Clock fallback cleanup.** The clk → DT property → 200 MHz fallback chain is
  reachable depending on DT generation; harmless, kept.

---

## 4. Finding ID registry

| ID | Severity | Status | Summary |
|---|---|---|---|
| SPI-001 | low (dormant) | fixed (v1.1) | CS deselect drove the other CS line low |
| SPI-002 | low (dormant) | fixed (v1.1) | CPOL/CPHA advertised, never programmed |
| SPI-003 | low (dormant) | fixed (v1.1) | 16/24/32 bpw advertised, byte-stream only |
| SPI-004 | info | fixed (v1.1) | sub-12.5 MHz requests rejected by the core via `min_speed_hz`; `dev_warn_once` fallback |
| SPI-005 | hygiene | fixed (v1.1) | comments translated to English |
| SPI-006 | **medium** | fixed (v1.2) | devm ordering unregisters/drains before CS parking and clock disable |
| SPI-007 | info | fixed (v1.1) | `MODULE_VERSION` + probe banner added |
| SPI-008 | info | fixed (v1.1) | dead full-duplex check dropped |
| SPI-009 | low (dormant) | fixed (v1.2) | active-high CS no longer advertised; duplicate inversion removed |
| SPI-010 | info | open / platform-dormant | no suspend/resume clock/register restoration |
| SPI-P01 | info | partial (v1.2) | `effective_speed_hz` reported; CONFIG caching deferred pending measurement |
| SPI-S01…S04 | — | implemented (v1.1) | §3 |
| SPI-S05, SPI-S06 | — | implemented (v1.2) | §3 |

---

## 5. Conclusion

The transfer engine that carries all 16 MB of persistent storage is sound for
the current mode-0, 8-bit, active-low CS0 NOR: bounded polling, correct
big-endian handling, correct alignment discipline and SPI-core serialization.
No remote or memory-safety issue was found. v1.2 closed the SPI-006 teardown
ordering issue and the dormant SPI-009 polarity bug.

The A2 recommendation to rerun the full storage gate (boot + JFFS2 stress +
backup byte-compare) on v1.2 was not run as a separate gate; the driver has
shipped since v4.0.0. The latest recorded on-target evidence is the A1 storage
gate (v1.1) and the V1 smoke test (v1.2). Neither exercises unbind, the path
SPI-006 changed.

v1.3 leaves the transfer engine as it was and adds the wear statistics in front
of it. That change passed the storage gate and the W1 checks above; it has not
been through an independent audit pass.
