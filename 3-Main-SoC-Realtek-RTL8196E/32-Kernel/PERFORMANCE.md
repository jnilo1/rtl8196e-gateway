# RTL8196E Ethernet Driver — Performance

All rows: standard release bench (`scripts/bench_release_iperf3.sh`), one image per
row, fresh boot, radio and userland quiesced, no gateway access during a measurement,
host direct-cabled to the gateway. TCP: 11 reps × 30 s, median (min–max). UDP:
3 reps × 20 s, median delivered rate and receiver loss. Every row recorded zero TCP
retransmissions and zero hard-counter failures. Rows marked ⁽¹⁾ predate the standard
bench and were measured with a shorter protocol (see the notes under each table).

Absolute levels move by a few Mbit/s between sessions; a difference between two rows
is only a finding when it was measured paired in the same session; those paired runs
live in the driver's performance archive.

## Stable line (Linux 6.18, production default)

| Release | Kernel | TCP RX host to gateway | TCP TX gateway to host | UDP RX at 100 Mbit/s offered | UDP TX unconstrained |
|---|---|---:|---:|---:|---:|
| v3.10.0 | 6.18.35 | 93.8 Mbit/s (93.2–94.0) | 68.7 Mbit/s (68.3–72.1) | 30.5 Mbit/s, 68% loss | 32.6 Mbit/s, 0% loss |
| v4.0.0 | 6.18.41 | 92.4 Mbit/s (91.8–92.6) | 71.4 Mbit/s (70.3–72.7) | 33.3 Mbit/s, 65% loss | 33.6 Mbit/s, 0% loss |
| v4.2.0 | 6.18.45 | 91.7 Mbit/s (91.1–92.5) | 82.8 Mbit/s (81.2–83.6) | 40.7 Mbit/s, 57% loss | 36.7 Mbit/s, 0% loss |
| v4.5.0 | 6.18.51 | 93.5 Mbit/s (92.5–93.9) | 82.8 Mbit/s (81.7–84.3) | 41.5 Mbit/s, 57% loss | 37.2 Mbit/s, 0% loss |
| v4.7.0 | 6.18.54 | 93.3 Mbit/s (93.1–93.8) | 82.6 Mbit/s (80.2–84.6) | 41.9 Mbit/s, 56% loss | 36.2 Mbit/s, 0% loss |
| v4.8.0 | 6.18.62 | 93.8 Mbit/s (93.1–93.9) | 83.7 Mbit/s (82.5–84.5) | 44.2 Mbit/s, 54% loss | 36.6 Mbit/s, 0% loss |
| v4.8.1 | 6.18.66 | 93.5 Mbit/s (93.0–93.8) | 83.5 Mbit/s (81.6–85.1) | 47.3 Mbit/s, 51% loss | 35.9 Mbit/s, 0% loss |
| v4.9.0 | 6.18.66 | 93.7 Mbit/s (93.2–93.9) | 83.7 Mbit/s (81.1–86.1) | 43.9 Mbit/s, 54% loss | 34.9 Mbit/s, 0% loss |
| v4.9.1 | 6.18.68 | 93.8 Mbit/s (93.6–94.0) | 87.0 Mbit/s (86.3–88.1) | 48.4 Mbit/s, 49% loss | 35.1 Mbit/s, 0% loss |
| v4.9.2 | 6.18.70 | 93.8 Mbit/s (93.7–94.0) | 86.8 Mbit/s (86.2–87.8) | 46.4 Mbit/s, 51% loss | 35.0 Mbit/s, 0% loss |
| v4.9.3 ⁽²⁾ | 6.18.71 | **93.8 Mbit/s (93.8–94.0)** | **87.3 Mbit/s (86.7–89.5)** | **69.6 Mbit/s, 27% loss** | **43.1 Mbit/s** |

Notes:
- v3.10.0, v4.0.0 and v4.2.0 were re-measured on the same day (2026-08-22) on the
  same rig with the final harness, so those three rows are directly comparable.
- From v4.2.0 on, the kernel places its hottest network code in the SoC's on-chip
  instruction memory; that is the TCP TX step between v4.0.0 and v4.2.0.
- TCP RX from v4.0.0 on includes the deliberate driver v2.23 checksum-integrity policy
  (about −2 %); it is not a regression.
- The v4.7.0 row (6.18.54, 2026-09-30) is the committed image with an I-MEM policy
  re-selected on 6.18.54 with an RX weight of 0.1. In the same session the previous
  policy (selected on 6.18.45, TX only) averaged 82.8 TX / 92.6 RX over three runs.
- The 6.18.62 row (2026-11-08) is the committed image with an I-MEM policy
  re-selected on 6.18.62 (RX weight 0.1; the 6.18.54 policy no longer fits the
  window). In a paired session the 6.18.54 v4.7.0 image averaged 83.5 TX /
  93.7 RX over three runs against 83.5 / 93.6 for this policy: the bump is
  throughput-neutral, and the row-to-row step comes from the session.
- The 6.18.66 row (2026-12-03) is the committed image with an I-MEM policy
  re-selected on 6.18.66 (RX weight 0.1; the 6.18.62 policy no longer fits the
  window). In a paired session the 6.18.62 v4.8.0 image averaged 84.3 TX /
  93.6 RX over three runs against 85.1 / 93.7 for this policy, and a 24-point
  confirmation against the 0.25 weight found no difference (TX −0.27 Mbit/s,
  95 % interval −1.01 to +0.48): the bump is throughput-neutral.
- The v4.9.0 row (2026-12-17) keeps the 6.18.66 policy; the kernel is built from
  rtl8196e-linux with Ethernet driver 2.26 and a text layout whose pad puts the
  network stack after the driver back on its v4.8.2 I-cache colours. On
  2026-12-17 it gave 84.8 TX / 93.8 RX (7 reps) paired against the previous
  development image (driver 2.25, 85.2 / 93.7 and 83.7 / 93.4 around it), which
  had itself given 84.2 / 93.4 against 84.8 / 93.7 and 84.6 / 93.7 for v4.8.2.
- The v4.9.1 row (2026-12-18) is 6.18.68 with an I-MEM policy selected by the
  fixed-trace QEMU replay (TX + 0.1 × RX) and no text layout. It was measured on an
  image whose text is byte-identical to the committed one (only the release string
  in `.data` differs).
- The v4.9.2 row (2026-12-24) is the committed image, with an I-MEM policy selected on
  6.18.70 (TX + 0.1 × RX, TCP traces only) and programs built with the v1.5.0 toolchain.
  The iperf3 on the gateway stayed the one of the earlier rows. Just before, in the
  same session and with the same protocol (TCP stress cut to 30 s), the v4.9.1 kernel
  code gave 93.8 RX / 86.7 TX, UDP 48.0 RX (50% loss) / 35.8 TX. TCP is unchanged; UDP
  read 2–3 % lower in both directions, on three reps each, hence the test below.
- UDP on 6.18.70 was then compared with the v4.9.1 image (6.18.68) in a paired session
  (2026-12-24): kernel partition alone reflashed, same rootfs, userdata and iperf3, order
  ABBA BAAB, 10 RX and 6 TX runs of 20 s per boot, analysis fixed beforehand, the boot as
  the unit. TX: 34.9 against 35.6 Mbit/s, −1.9 % (95 % interval −3.5 to −0.4 %), lower in
  all four pairs. RX: 48.2 against 47.7, +1.2 % (−0.2 to +2.6 %), no drop. The RX mean of
  a boot moves between 46.9 and 49.1 Mbit/s: the 3 RX runs of a release bench cannot show
  a difference of 2–3 %.
- After v4.9.2, the I-MEM policy of 6.18.70 was selected again, this time with a UDP TX
  trace (`scripts/imem/README.md`). Paired session of 2026-12-26 against the v4.9.2 image:
  same protocol as the previous note, order ABBA BAAB, plus 6 TCP TX and 4 TCP RX runs of
  20 s per boot, no TCP retransmission. Same sources, only the placement differs:

  | Mbit/s | v4.9.2 policy | New policy | Difference | 95 % interval |
  |---|---:|---:|---:|---:|
  | UDP TX | 34.9 | 38.2 | +9.4 % | +8.0 to +10.8 % |
  | UDP RX | 48.2 | 47.1 | −2.3 % | −4.7 to +0.05 % |
  | TCP TX | 86.0 | 85.5 | −0.55 % | −1.10 to −0.01 % |
  | TCP RX | 93.5 | 93.5 | −0.02 % | −0.3 to +0.3 % |

  The limit set beforehand for TCP TX, a mean loss of 0.5 %, is slightly exceeded; the
  maintainer accepted it. The UDP RX loss is likely, not proven.

- ⁽²⁾ The v4.9.3 row (2026-12-27) comes from one session with the v4.9.2 kernel, one flash and
  one boot per kernel. The images benched are those of the release except for the version
  string, the build stamp and the build-id: same code at the same addresses. The gateway ran
  the iperf3 shipped since v4.9.2, without `sync`, instead of the one of the earlier rows:
  **UDP does not compare with those rows**. The UDP TX loss was not recorded here. In that
  session, medians in Mbit/s (min–max):

  | | 6.18.70, v4.9.2 | 6.18.71 | Change |
  |---|---:|---:|---:|
  | TCP TX | 87.1 (86.7–88.6) | 87.3 (86.7–89.5) | +0.2 % |
  | TCP RX | 94.0 (93.8–94.0) | 93.8 (93.8–94.0) | −0.2 % |
  | UDP TX | 39.5 (39.0–39.7) | 43.1 (42.6–43.1) | +9.1 % |
  | UDP RX | 70.1 (69.5–70.2) | 69.6 (67.7–70.1) | −0.7 % |

  One boot per kernel, and 3 runs in UDP: a change under 1 % means nothing here.

## Development line (Linux 7.x, experimental)

| Release | Kernel | TCP RX host to gateway | TCP TX gateway to host | UDP RX at 100 Mbit/s offered | UDP TX unconstrained |
|---|---|---:|---:|---:|---:|
| pre-4.0.0, never tagged ⁽¹⁾ | 7.1.3 | 88.6 Mbit/s (88.2–88.9) | 69.6 Mbit/s (68.1–70.4) | — | — |
| v4.0.0 ⁽¹⁾ | 7.1.7 | 88.8 Mbit/s (87.9–88.9) | 70.0 Mbit/s (69.0–71.2) | 35.5 Mbit/s, 63% loss | 31.4 Mbit/s, 0% loss |
| v4.2.0 | 7.1.9 | 92.8 Mbit/s (91.8–93.4) | 82.8 Mbit/s (81.4–84.2) | 43.2 Mbit/s, 55% loss | 34.3 Mbit/s, 0% loss |
| v4.5.0 | 7.2.5 | 93.7 Mbit/s (91.9–93.8) | 84.3 Mbit/s (82.3–85.8) | 41.5 Mbit/s, 57% loss | 35.1 Mbit/s, 0% loss |
| v4.7.0 | 7.2.8 | 93.7 Mbit/s (92.8–93.9) | 86.3 Mbit/s (85.1–87.0) | 43.3 Mbit/s, 55% loss | 36.2 Mbit/s, 0% loss |
| v4.8.0 | 7.3.3 | 93.2 Mbit/s (92.6–93.7) | 86.1 Mbit/s (83.6–87.7) | 46.2 Mbit/s, 52% loss | 36.6 Mbit/s, 0% loss |
| v4.8.1 | 7.3.7 | 93.6 Mbit/s (91.7–93.7) | 86.6 Mbit/s (85.3–87.7) | 42.2 Mbit/s, 56% loss | 35.9 Mbit/s, 0% loss |
| v4.9.0 | 7.3.9 | 93.0 Mbit/s (91.3–93.6) | 83.0 Mbit/s (82.1–85.0) | 40.3 Mbit/s, 58% loss | 37.2 Mbit/s, 0% loss |
| v4.9.1 | 7.3.9 | 93.6 Mbit/s (93.4–94.0) | 88.7 Mbit/s (87.7–92.8) | 47.9 Mbit/s, 50% loss | 35.7 Mbit/s, 0% loss |
| v4.9.2 | 7.3.10 | 93.9 Mbit/s (93.8–94.0) | 90.2 Mbit/s (88.9–91.7) | 46.5 Mbit/s, 51% loss | 34.7 Mbit/s, 0% loss |
| v4.9.3 ⁽²⁾ | 7.3.11 | **93.8 Mbit/s (93.8–94.0)** | **89.7 Mbit/s (88.8–92.2)** | **71.9 Mbit/s, 25% loss** | **41.2 Mbit/s** |

Notes:
- ⁽¹⁾ 7.1.3 (2026-07-17) and 7.1.7 (2026-08-08): 3 RX reps and 10 TX reps of 30 s,
  measured before the standard bench existed; 7.1.3 had no UDP phase. Their RX
  medians sit lower than the 2026-08 rows partly because of that protocol.
- 7.1.9 is the 2026-08-21 qualification run of the shipped v4.2.0 image; 7.2.5 was
  measured on 2026-09-13.
- The v4.7.0 row (7.2.8, 2026-09-30) is the first 7.2 image with an I-MEM policy
  selected on its own kernel (RX weight 0.5); 7.2.5 carried the 7.1.9 policy.
- The 7.3.3 row (2026-11-09) is the first 7.3 image, with an I-MEM policy
  selected on 7.3.3 (RX weight 0.25). In a paired session on 2026-11-08/09 the
  7.2.8 v4.7.0 image averaged 86.9 TX / 93.6 RX over four runs against 86.5 /
  93.3 for this policy; 7.3.3 with the 7.2.8 policy carried over gave 83.7 TX.
- The 7.3.7 row (2026-12-03) is the committed image with an I-MEM policy
  re-selected on 7.3.7 (RX weight 0.25; the 7.3.3 policy no longer fits the
  window). In a paired session the 7.3.3 v4.8.0 image averaged 86.1 TX /
  93.4 RX over three runs against 86.4 / 93.0 for this policy; weight 0.1 lost
  2.4 Mbit/s of RX.
- The v4.9.0 row (7.3.9, 2026-12-17) carries the 7.3.7 policy, which verifies on
  7.3.9, and a text layout like the 6.18 one. The 7.3.7 → 7.3.9 bump itself was
  never benched against 7.3.7; its TX median sits 3.6 Mbit/s under the v4.8.1 row,
  a gap no paired run has yet split between the kernel bump, the driver changes
  and the session.
- The v4.9.1 row (7.3.9, 2026-12-18) carries a policy selected on 7.3.9 by the
  fixed-trace QEMU replay and no text layout, measured on an image with the same
  text as the committed one. In a paired session the new policy beat the 7.3.7
  policy by +4.7, +4.8 and +4.9 Mbit/s TX with RX unchanged (3 of 12
  pre-registered rounds, not a sealed confirmation).
- The v4.9.2 row (7.3.10, 2026-12-24) is the committed image, with a policy selected on
  7.3.10. 7.3.9 was not measured again in that session, so the difference with the v4.9.1
  row (+1.5 TX, −1.4 UDP RX, −1.0 UDP TX) is not a finding.
- ⁽²⁾ v4.9.3 (7.3.11, 2026-12-27): same session and same reservations as the 6.18.71 row above.

  | | 7.3.10, v4.9.2 | 7.3.11 | Change |
  |---|---:|---:|---:|
  | TCP TX | 90.5 (88.8–91.3) | 89.7 (88.8–92.2) | −0.9 % |
  | TCP RX | 93.9 (93.8–94.0) | 93.8 (93.8–94.0) | −0.1 % |
  | UDP TX | 40.0 (39.8–40.1) | 41.2 (41.1–41.3) | +3.0 % |
  | UDP RX | 64.5 (61.3–65.0) | 71.9 (71.8–72.3) | +11.5 % |

  One boot per kernel, and 3 runs in UDP: a change under 1 % means nothing here.
- The two lines are never compared across rows: each row is one session.

## QEMU prediction

Since v4.9.2 every release also records what the cost model of rtl8196e-linux
(`tests/qemu/nat/calibrate.py`) predicts for the same four figures, so that the
prediction can be compared with the bench over time. It runs on a simulated clock: the
host and its load do not change the result. The costs are the ones frozen in the
platform's `costs.json`, never fitted on the release being predicted, and the prediction
is made from the released `vmlinux` before its bench. Medians, Mbit/s:

| Release | Kernel | TCP RX predicted / measured | TCP TX predicted / measured | UDP RX predicted / measured | UDP TX predicted / measured |
|---|---|---:|---:|---:|---:|
| v4.9.1 | 6.18.68 | 93.7 / 93.8 (−0 %) | 72.4 / 86.7 (−16 %) | 37.6 / 48.0 (−22 %) | 35.9 / 35.8 (+0 %) |
| v4.9.2 | 6.18.70 | 93.6 / 93.8 (−0 %) | 72.2 / 86.8 (−17 %) | 37.8 / 46.4 (−19 %) | 35.0 / 35.0 (+0 %) |
| v4.9.1 | 7.3.9 | 93.2 / 93.6 (−0 %) | 74.1 / 88.7 (−16 %) | 35.8 / 47.9 (−25 %) | 35.3 / 35.7 (−1 %) |
| v4.9.2 | 7.3.10 | 93.6 / 93.9 (−0 %) | 74.0 / 90.2 (−18 %) | 38.0 / 46.5 (−18 %) | 35.9 / 34.7 (+3 %) |

- The two v4.9.2 rows were predicted before their bench. The v4.9.1 rows were computed
  afterwards on rebuilt kernels: both are byte-identical in text to the released images.
  6.18.68 is compared with the
  2026-12-24 reference session, 7.3.9 with its 2026-12-18 bench.
- What it got right: no TCP change between the two releases on either line, and 7.3 ahead
  of 6.18 in TCP TX. It does not resolve changes of a few percent: the platform documents
  up to 5 % between two builds that mean nothing. In UDP, 3 runs of a bench do not settle
  such changes either: the bench read RX 3 % lower on 6.18.70, the paired test above did
  not (+1.2 %, −0.2 to +2.6 %). Against that paired test the predicted changes are close
  (RX +0.5 %, TX −2.5 %, measured −1.9 %); one case proves nothing. 7.3 had no paired test.
- TCP TX is low by 16–18 %, a stable bias. UDP RX is low because of the program: the
  gateway's iperf3 still contains `sync`, which the emulator has made trap, as the board
  does, since 2026-12-24, two days after the costs were fitted. With the iperf3 of this
  release, which has none, the model gives 53.5 on 6.18.68. That iperf3 has not been
  benched on a gateway.
- The policy change after v4.9.2 was predicted before its paired test, with the model of the
  platform's `dev` branch (f060904), 16 passes per kernel, mean change ± standard error:
  UDP TX +9.1 ± 0.3 % (measured +9.4), UDP RX −1.8 ± 0.6 % (−2.3), TCP TX −0.1 ± 0.4 %
  (−0.55), TCP RX with 8 streams 0.0 ± 0.5 % (not measured; one stream: −0.02). One UDP TX
  pass of the v4.9.2 kernel carried almost no traffic and is left out.
- On 2026-12-27 the v4.9.3 kernels were predicted before their bench, together with the v4.9.2
  ones, with the model of rtl8196e-linux 4b7e335 and the iperf3 of v4.9.2, which has no `sync`.
  They compare with each other, not with the table above. Medians, Mbit/s, predicted /
  measured the same day:

  | Kernel | TCP RX | TCP TX | UDP RX | UDP TX |
  |---|---:|---:|---:|---:|
  | 6.18.70, v4.9.2 | 94.1 / 94.0 | 88.5 / 87.1 | 66.2 / 70.1 | 37.7 / 39.5 |
  | 6.18.71, v4.9.3 | 94.2 / 93.8 | 88.7 / 87.3 | 66.8 / 69.6 | 40.8 / 43.1 |
  | 7.3.10, v4.9.2 | 94.1 / 93.9 | 89.2 / 90.5 | 64.3 / 64.5 | 38.8 / 40.0 |
  | 7.3.11, v4.9.3 | 94.0 / 93.8 | 88.1 / 89.7 | 70.0 / 71.9 | 39.7 / 41.2 |

  Mean change from v4.9.2, predicted / measured (medians): UDP TX +7.4 / +9.1 % on 6.18.71 and
  +2.4 / +3.0 % on 7.3.11, UDP RX +7.5 / +11.5 % on 7.3.11. The other changes are too small
  for the model and for this bench.

  One UDP TX pass of 6.18.70 carried no traffic and is left out; its cause is not known. Means,
  errors and the 8-stream cases: `scripts/imem/README.md`.
- Exact values, digests and commands: `qemu_predictions.tsv`.

| Kernel I-cache misses per MiB, released policy | TCP TX | TCP RX |
|---|---:|---:|
| v4.9.1, 6.18.68 | 153,132 | 135,370 |
| v4.9.2, 6.18.70 | 138,504 | 127,862 |
| v4.9.1, 7.3.9 | 141,313 | 143,839 |
| v4.9.2, 7.3.10 | 140,511 | 136,204 |

These come from the I-MEM campaigns (`scripts/imem/README.md`), each on its own traces.

## History

The detailed campaign record that used to follow these tables — per-driver-version
gate runs (v2.9 to v2.24), paired A/B experiments, the I-cache geometry
measurements, the on-chip SRAM work, the TX/RX per-packet CPU decompositions, the
levers explored and the in-driver instrumentation notes — was moved out of the
tree on 2026-09-14 to keep this file readable. It is unchanged in the public
release tag v4.4.0:

```sh
git show v4.4.0:3-Main-SoC-Realtek-RTL8196E/32-Kernel/files-6.18/drivers/net/ethernet/rtl8196e-eth/PERFORMANCE.md
```

References in the driver's documentation (rtl8196e-linux,
`kernel/files-<line>/drivers/net/ethernet/rtl8196e-eth/`) to a "v2.x entry",
"Levers explored", "In-driver instrumentation" or the "TX path per-packet
decomposition" of `PERFORMANCE.md` point at that archived version. This file lived
next to the driver until the kernel port moved to rtl8196e-linux; it stays with the
firmware because its figures depend on this firmware's configuration and I-MEM policy.
