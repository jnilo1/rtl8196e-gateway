# spi-rtl819x — design notes

| | |
|---|---|
| **Last updated** | 2026-12-04 |
| **Driver version** | 1.3 |
| **Maintained kernels** | Linux 6.18 and 7.3, identical source |

Architecture companion to [`AUDIT.md`](AUDIT.md). This driver is the sole
path to the 16 MB GD25Q127C SPI NOR — bootloader, kernel, squashfs rootfs
and JFFS2 userdata all live behind it. Treat it as storage-critical: the
bar for touching it is a full boot + JFFS2 stress + `backup_gateway.sh`
byte-compare, not a smoke test.

## 1. Provenance

Adapted from Weijie Gao's out-of-tree RTL819x SPI controller driver
(`MODULE_AUTHOR` preserved), modernized for 6.x during the port:
`devm_spi_alloc_host`, `readl_poll_timeout`-bounded waits, per-transfer
divisor selection, parked-CS defaults, and a devres quiesce action
(`realtek_spi_quiesce()`, registered just before
`devm_spi_register_controller()`) that parks CS and disables the clock only
after the SPI core has unregistered the controller and drained its queue;
`shutdown()` reuses the same idempotent body. The register semantics are
vendor lore (no public datasheet for this block): the READY bit is written
back alongside the CS bits, and DATA-register accesses trigger the
transfer clocks. Empirically validated by every boot since v3.0.

## 2. Hardware model

Three registers at `spi@1200` (LX bus, 200 MHz parent clock):

| Register | Offset | Contents |
|---|---|---|
| CONFIG | 0x00 | clock divisor index [31:29] (÷{2,4,…,16}), read/write byte-order swap bits [28:27] (set on BE), CS deselect time [26:22] (driver always writes max=31) |
| CONTROL/STATUS | 0x08 | CS0/CS1 level bits [31:30] (1 = line high = deselected), transfer length−1 [29:28] (1–4 bytes), READY [27] |
| DATA | 0x0c | read = clock in N bytes, write = clock out N bytes |

No IRQ, no FIFO beyond the 4-byte data register, no DMA: a pure polled
shift register. The flash runs at `spi-max-frequency = 25 MHz` → divisor 8
(exact at 200 MHz).

## 3. Transfer model

The SPI core calls `realtek_spi_transfer_one_acct()`, which looks at the
message for the wear statistics (§7) and then calls `realtek_spi_transfer_one()`
— the transfer engine, unchanged since v1.2 (half-duplex, enforced by
`SPI_CONTROLLER_HALF_DUPLEX`):

1. Pick the divisor for this transfer's `speed_hz` (first ÷ giving
   rate ≤ request; the core rejects requests below ÷16) and rewrite
   CONFIG. The driver reports that selected rate through
   `effective_speed_hz`.
2. TX or RX in three phases: leading bytes until the buffer is
   word-aligned (1-byte transfers), 4-byte words, trailing bytes. Each
   beat is `READY`-polled with a 10 ms `readl_poll_timeout` cap — write
   beats poll *after* pushing DATA, read beats poll *before* pulling DATA.
3. On big-endian (this platform) the CONFIG byte-order bits handle the
   word lanes; `realtek_spi_make/resolve_data` shift partial words into
   the right lanes for 1-byte beats.

`set_cs` keeps a shadow (`ioc_base`) of the CS-bits + READY pattern that
`rtk_set_txrx_size` re-writes with each length change — CS state and
length share the CONTROL/STATUS register, so the shadow is what keeps a
multi-beat transfer from glitching CS. Deselect parks both physical lines
high. Only active-low CS is advertised: supporting active-high safely
would require per-line idle-polarity tracking for a two-device bus.

## 4. Concurrency

None inside the driver, by design: the SPI core's message queue serializes
all transfers per controller, and `ioc_base` is only mutated inside that
pipeline (`set_cs` → `transfer_one`). No spinlock, no atomic, nothing to
get wrong on the UP Lexra. On detach, devres LIFO ordering unregisters the
controller and drains that queue before the earlier quiesce action parks CS
and disables the optional clock.

The wear counters (§7) are written only inside that pipeline and read without
a lock from sysfs. The per-block counters and the erase total are one word
each. `nor_program_bytes` is 64 bits on a 32-bit CPU: its read is consistent
here because the kernel is uniprocessor and non-preemptible and the counter is
never written from interrupt context; on an SMP build a read could see a torn
value once.

## 5. Consumers

```
spi-rtl819x ← spi core ← jedec,spi-nor (flash@0, 25 MHz)
                            └── mtd fixed-partitions:
                                boot+cfg (128 KB, read-only)
                                linux    (1.9 MB, kernel)
                                rootfs   (2 MB, squashfs)
                                jffs2-fs (12 MB, JFFS2 userdata)
```

The `read-only` flag on `boot+cfg` is enforced by the mtd core. Everything
the gateway is survives behind this one polled controller — which is also
why the flashing tools (`flash_remote.sh`, boothold+TFTP) deliberately
bypass Linux for partition writes where possible.

## 6. Invariants

1. **Storage gate.** Any change — even "obviously correct" ones — ships
   only with boot + JFFS2 stress + backup byte-compare validation.
2. **The BE byte-order bits and the shift helpers move together.** The
   CONFIG swap bits handle 4-byte beats, the helpers handle 1-byte beats;
   changing one without the other corrupts every odd-length transfer.
3. **`ioc_base` must contain the current CS pattern whenever a transfer is
   in flight** — `rtk_set_txrx_size` rewrites the whole CONTROL/STATUS
   register from it on every length switch.
4. **Polling stays bounded.** 10 ms per beat via `readl_poll_timeout`; no
   raw `while (!READY)` loops, ever — a wedged flash must surface as
   `-ETIMEDOUT`, not a hung kernel.
5. **Max CS deselect time (31) stays** unless a measured reason appears;
   it costs nothing at our transfer sizes and is part of the
   empirically-validated envelope.
6. **Teardown ordering is storage integrity.** The controller unregister
   action must run before CS is parked or the clock is disabled. Keep the
   quiesce devm action registered before `devm_spi_register_controller()`.
7. **The statistics code moves no other code.** It stays in
   `.text.unlikely.rtk_nor_stats`, new fields go at the end of
   `struct realtek_spi_data`, and `realtek_spi_transfer_one()` stays
   `noinline`. Check it after any change to this file (§7, "Placement").

## 7. Wear statistics (v1.3)

What wears a NOR flash is erasing: the GD25Q127C is specified for a minimum of
100,000 program/erase cycles per block. The driver counts the erase commands it
sends, per 64 KiB block, and the bytes it programs, so that the wear of a
running gateway is a measured figure.

### What is counted

The SPI NOR layer has no native path on this controller: each flash operation
arrives as one SPI message of plain transfers — the command byte, the address,
then the data. When the first transfer of a message on CS0 comes in,
`rtk_nor_account()` walks the message once, collects its first four transmitted
bytes (command and 24-bit address) and adds up the transmitted bytes that
follow:

| Command | Effect |
|---|---|
| `0xD8` (64 KiB erase), `0x52` (32 KiB), `0x20` (4 KiB) | +1 for the 64 KiB block the address falls in, +1 on the total |
| `0x02` (page program) | data bytes added to the bytes programmed |
| anything else, and any message with a receive phase | nothing |

A 4 KiB or 32 KiB erase counts as an erase of its whole 64 KiB block: an
over-estimate, never an under-estimate. This build erases in 64 KiB units only
(`CONFIG_MTD_SPI_NOR_USE_4K_SECTORS` is off). The top address byte is the block
number, 0 to 255, which is exactly a 16 MiB flash; four-byte-address commands
are not counted. A message is counted when it starts, so a transfer that then
fails is still counted.

### Reading them

Three read-only files in `/sys/bus/platform/drivers/realtek-spi/18001200.spi/`,
all counted from boot:

| File | Contents |
|---|---|
| `nor_erase_total` | erase commands sent |
| `nor_erases` | one `<block> <erases>` line per block erased at least once |
| `nor_program_bytes` | data bytes programmed |

Blocks are numbered over the whole chip. The JFFS2 partition starts at
`/sys/class/mtd/mtd3/offset` (4 MiB), so its blocks are 64 to 255. The counters
are not persistent: divide by the uptime to get a rate. Bytes programmed
include the 12-byte header JFFS2 rewrites in place to mark a node obsolete,
which consumes no space.

### Placement

This driver is linked ahead of `drivers/net` and `net/`. Any byte added to its
main text moves every network function after it, and on this CPU the address
of hot code modulo 8 KiB (its I-cache colour) is worth several Mbit/s — see
`scripts/imem/README.md`. The statistics are therefore built so that no
existing function moves:

- every new function is in `.text.unlikely.rtk_nor_stats`. The kernel links
  `.text.unlikely` before the page-aligned start of the main text, and that
  region has spare room up to the page boundary;
- the section is named explicitly. With `__cold`, GCC also treats as cold a
  function whose only caller is cold: it moved `realtek_spi_transfer_one()` and
  `rtk_wait_ready()` out of the main text, which shifted the whole kernel by one
  page;
- `realtek_spi_transfer_one()` is `noinline`, so it stays the function it was
  when the SPI core called it directly; the probe only stores a different
  address in `transfer_one`, so its size does not change either;
- the new fields are at the end of `struct realtek_spi_data`.

The check is a comparison of `System.map` before and after: every symbol
between `__hot_text_start` and `_etext` must keep its address.

| Line | Room before the change | New code | Result |
|---|---|---|---|
| 6.18.66 | 980 bytes | 520 bytes | all 14,215 main-text symbols at the same address |
| 7.3.7 | 232 bytes | 520 bytes | the region crosses a page: all 14,549 main-text symbols move together by 4,096 bytes |

Static data is not neutral: the attribute structures and their strings move
about 1,800 data symbols that follow them by 64 to 280 bytes on both lines.
