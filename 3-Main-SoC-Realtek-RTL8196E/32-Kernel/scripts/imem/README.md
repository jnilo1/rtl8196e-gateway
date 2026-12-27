# RTL8196E I-MEM placement: the gateway's campaign

The RTL8196E has a 16 KiB on-chip instruction memory (I-MEM). Code placed there
never misses the I-cache. Which input sections go there is chosen per exact
kernel release by this firmware, and recorded as an ordered policy in
`policies/<KERNEL_VERSION>.tsv`; a production build applies the policy matching
its pinned point release. Without one, the window stays empty (since
rtl8196e-linux v1.2.0 the platform places nothing there by itself), which costs
about 11 Mbit/s of TCP TX (the v4.0.0 → v4.2.0 step in `PERFORMANCE.md`).

This directory holds the scripts that select and confirm those policies. The
platform supplies the tools they call: the Python I-MEM tools and
`exclude.tsv` in `kernel/imem/`, and the QEMU model, I-cache plugin and replay
in `tests/qemu/`, of the rtl8196e-linux checkout named by `PLATFORM_SRC`, which
every script here requires. Tool names below without a path are the platform's.
Work products (references, traces, candidates, bench results) go under
`32-Kernel/imem-work/` or a scratch directory, which git does not track: archive
them (with a `SHA256SUMS`) before any `clean` or worktree removal.

| | rtl8196e-linux (`PLATFORM_SRC`) | This directory |
|---|---|---|
| Mechanism | I-MEM window, relink with local holes, safety gates of the build | — |
| Formats | policy (`write_policy.py`, `verify_policy.py`), text layout (`text_layout.py`) | the shipped files: `policies/<version>.tsv`, `layouts/<version>/` |
| QEMU replay | model, I-cache plugin, `replay.py`, `icache-replay` (`tests/qemu/`) | `run_replay_campaign.sh`, `isolated_replay.sh`, `capture_replay.py`, `search_replay.py`, `replay-search/`, `build_replay_flash.sh` |
| Hardware tools | `profile_decode.py`, `select_profile.py`, `weight_curve.py`, `apply_local_holes.py`, `check_local_holes.py`, `scan_dynamic_code.py`, `propose_text_pads.py`, `confirm_results.py`, `exclude.tsv` | `build_profile_reference.sh`, `capture_profile.sh`, `analyze_captures.sh`, `build_optimized_candidate.sh`, `screen_candidates.sh`, `confirm_candidates.sh` |
| Measurement | — | captures, release and paired benches, the promotion decision |
| Build | `kernel/build_kernel.sh` applies whatever policy it is given | `../../build_kernel.sh` passes `policies/` and `layouts/`; a version without a policy builds with an empty window |

A campaign usually runs on a platform commit not yet pinned, so its builds need
`PLATFORM_UNPINNED=1`; no image built that way is shipped. The scripts take the
Lexra toolchain on `PATH`, or else the one in the repository's `x-tools/`, as
the build does. The bench gateway runs this firmware, with `iperf3` in
`/userdata/usr/bin`.

## Shipped policies

| Policy | Sections | Occupation | Selected by | Release bench (TX / RX, Mbit/s) |
|---|---:|---:|---|---|
| `6.18.71.tsv` | 138 | 15,868 / 15,872 B | QEMU traces, TCP and UDP in both directions | 87.3 / 93.8 (v4.9.2: 87.1 / 94.0) |
| `7.3.11.tsv` | 120 | 15,868 / 15,872 B | QEMU traces, TCP and UDP in both directions | 89.7 / 93.8 (v4.9.2: 90.5 / 93.9) |

Both were selected on 2026-12-27 on the kernels they are used with, once the sources were
frozen (rtl8196e-linux 4b7e335), and benched the same day against the v4.9.2 kernels
(`PERFORMANCE.md`; UDP TX +9.1 % on 6.18.71 and +3.0 % on 7.3.11). Per line:

- **Traces:** empty-window kernel, six cases (TCP TX and RX with 1 and 8 streams, UDP TX and
  RX), three 20-second captures per case at different memory offsets, two at a time on an
  idle host. Two per case feed the search; the third is kept aside and only checks it.
- **Score:** misses are turned into time per MiB, at 0.2 / 0.4 µs per miss for TCP TX with 1 / 8
  streams, 0.155 / 0.35 for TCP RX, 0.165 for UDP TX and 0.19 for UDP RX. The shipped
  policies weigh the relative gains 3, 1, 0.1, 0.2, 0.1 and 0.1 in that order. Limits, against
  the v4.9.2 policy on the same kernel: no loss in TCP TX nor in TCP RX with 8 streams, at
  most 1 % in TCP RX with 1 stream and in UDP RX, at least +7.5 % in UDP TX on 6.18 and no
  loss on 7.3.
- **Search:** a local search that exchanges sections, 340 s, started from the v4.9.2 policy, three
  earlier 6.18.70 candidates and an empty window. It is not `run_replay_campaign.sh`, and its
  program is not in this repository yet.
- **Choice:** three candidates per line were simulated with the v4.9.2 kernels in one batch
  (16 passes per case, the iperf3 of v4.9.2, the platform's frozen costs). The maintainer
  chose the one that favours TCP. On 7.3.11 the two others gain more UDP (TX +17 and +25 %,
  RX +33 and +25 %) but their TCP TX median falls 2.8 and 2.9 Mbit/s below v4.9.2, over the
  2 Mbit/s of the release rule; the shipped one falls 1.1 below.

Simulated means in Mbit/s, change ± one standard error:

| Case | 6.18.70, v4.9.2 | 6.18.71 | Change | 7.3.10, v4.9.2 | 7.3.11 | Change |
|---|---:|---:|---:|---:|---:|---:|
| TCP TX, 1 stream | 88.18 | 88.38 | +0.2 ± 0.5 % | 88.95 | 87.82 | −1.3 ± 0.6 % |
| TCP TX, 8 streams | 71.70 | 71.88 | +0.3 ± 0.5 % | 75.47 | 76.22 | +1.0 ± 0.6 % |
| TCP RX, 1 stream | 94.09 | 94.13 | 0.0 ± 0.1 % | 94.10 | 93.92 | −0.2 ± 0.1 % |
| TCP RX, 8 streams | 91.73 | 92.31 | +0.6 ± 0.5 % | 91.34 | 89.80 | −1.7 ± 0.7 % |
| UDP TX | 37.89 | 40.69 | +7.4 ± 0.3 % | 38.78 | 39.70 | +2.4 ± 0.2 % |
| UDP RX, 100 Mbit/s offered | 66.15 | 67.02 | +1.3 ± 0.6 % | 64.68 | 69.51 | +7.5 ± 1.6 % |

On the same new kernels, the v4.9.2 policies give −0.7 ± 0.5 % (6.18.71) and −3.2 ± 0.5 %
(7.3.11) in TCP TX with 1 stream.

### Earlier policies

A 6.18.70 policy of 134 sections, never released, was selected after v4.9.2. The v4.9.2 one
(127 sections) was selected on TCP traces only and cost 1.9 % of UDP TX against v4.9.1. The new one minimized, on the traces of the
2026-12-24 campaign plus one 20-second UDP TX trace of the same empty-window kernel:

```text
J(S) = TCP_TX(S) + 0.1 × TCP_RX(S) + 0.1 × UDP_TX(S) × TCP_TX(B) / UDP_TX(B)
```

in misses per receiver MiB, `B` being the v4.9.2 policy. The ratio brings UDP, whose misses
per MiB are several times those of TCP, to the scale of TCP TX. Kernel I-cache misses per
receiver MiB (UDP RX has no weight; the last column is a second UDP TX trace, not used by
the search):

| 6.18.70 placement | TCP TX mean | TCP RX | UDP TX | UDP RX | UDP TX, second trace |
|---|---:|---:|---:|---:|---:|
| empty | 266,791 | 278,558 | 1,166,199 | 872,857 | 1,160,340 |
| v4.9.2 (127 sections) | 138,504 | 127,862 | 970,221 | 447,656 | 946,996 |
| after v4.9.2 (134 sections) | 139,413 | 132,569 | 838,286 | 475,540 | 818,329 |

The two UDP TX weights tried were 0.1 and 0.25, without a finer sweep: nothing shows that
0.1 is the best value. At 0.25 the search saved more UDP TX misses (−27 % against v4.9.2)
but cost more on TCP (TX +2.4 %, RX +10 %), and the platform's cost model predicted a loss
of 0.7 to 1.1 % in TCP TX and 2 to 4 % in TCP RX with 8 streams; that policy was not tried
on hardware.

To repeat it, run the campaign below with `REPLAY_UDP_TX_WEIGHT=0.1` and
`REPLAY_BASELINE` naming the v4.9.2 policy
(`git show v4.9.2:<path of policies/6.18.70.tsv>`). What was checked on 2026-12-27:

- On the same traces the search gives exactly this policy, and exactly the v4.9.2 policy
  without the UDP traces.
- On new traces it gives a close neighbour, because no two captures carry the same traffic:
  six traces captured again on an idle host gave 133 sections, 130 of them in common with
  those 134. Misses on those new traces, against the v4.9.2 policy:

  | Policy | TCP TX | TCP RX | UDP TX |
  |---|---:|---:|---:|
  | 134 sections | +0.5 % | +3.7 % | −13.5 % |
  | neighbour | +0.3 % | +3.8 % | −13.1 % |

  The policy of 134 sections is the one measured on the gateway; the neighbour was not.

The 7.3.10 policy of v4.9.2 was selected on TCP traces only.

The 2026-12-24 campaigns (same settings as below, platform v1.5.0) gave, in kernel
I-cache misses per receiver MiB:

| Placement | TX mean | RX |
|---|---:|---:|
| 6.18.70 empty | 266,791 | 278,558 |
| 6.18.70 optimized, v4.9.2 policy (127 sections, 15,872 B) | 138,504 | 127,862 |
| 7.3.10 empty | 249,658 | 228,628 |
| 7.3.10 optimized (135 sections, 15,872 B) | 140,511 | 136,204 |

Neither has a previous-policy row: the 6.18.68 policy needs 15,900 bytes on 6.18.70, and
the 7.3.9 policy names `ip_mtu_locked`, which 7.3.10 no longer has as a section.

The policies before them, 6.18.68 and 7.3.9, were benched on 2026-12-18
(`3-Main-SoC-Realtek-RTL8196E/CHANGELOG.md`).
On 7.3.9 a paired session against the previous, profile-selected policy gave
+4.7, +4.8 and +4.9 Mbit/s TX with RX unchanged (3 rounds). No text layout is
recorded for either release.

The 2026-12-18 campaigns (three 20-second TX and one RX capture per kernel,
each from its own boot, RX weight 0.1, unpadded text) scored each release's
empty window, previous policy and optimized candidate on the same traces.
Kernel I-cache misses per receiver MiB:

| Placement | TX mean | RX |
|---|---:|---:|
| 6.18.68 empty | 277,996 | 213,216 |
| 6.18.68 optimized (141 sections, 15,868 B) | 153,132 | 135,370 |
| 7.3.9 empty | 265,138 | 274,007 |
| 7.3.9 previous policy (101 sections, 15,868 B) | 167,857 | 150,434 |
| 7.3.9 optimized (141 sections, 15,872 B) | 141,313 | 143,839 |

The 6.18.66 policy needs 15,996 bytes on 6.18.68 and does not fit, so 6.18.68
has no previous-policy row. On 7.3.9 the candidate saves 15–17 % of the
previous policy's TX misses on every transfer and 4.4 % of its RX misses.
Replaying each linked candidate reproduced the search's final counters
exactly. The search outputs (policies, census, scores, inputs) and the
linked-replay checks are archived privately; the raw traces and reference
builds were not kept, so reproducing a campaign means running
`run_replay_campaign.sh` again, captures included.

## Method 1 — fixed-trace QEMU replay (preferred)

Record the TCP workload once on an empty-window kernel under QEMU, replay the
same trace offline against candidate placements, pick the placement that
minimizes I-cache misses, then validate it on hardware. Every placement of one
release is scored on exactly the same instruction stream, so the search is not
limited by bench noise.

Objective, in kernel I-cache misses per receiver MiB, on the platform's model of
the RLX4181 I-cache (2-way, 512 sets, 16-byte lines, LRU):

```text
J(S) = mean(TX misses / MiB) + 0.1 × mean(RX misses / MiB)
```

UDP can weigh in too (off by default). Its misses per MiB are several times those of
TCP, so they are first scaled to TCP TX, using the misses of a baseline policy `B`
(normally the shipped one) on the same traces:

```text
J(S) += w_ut × UDP_TX(S) × TX(B) / UDP_TX(B) + w_ur × UDP_RX(S) × TX(B) / UDP_RX(B)
```

A UDP weight therefore reads as a share of the TCP TX weight. UDP RX is counted per
MiB that iperf3 received: the misses of dropped datagrams count, their bytes do not.

The model has no refill cost, D-cache, DMA or timing feedback, and no calibrated
conversion from misses to Mbit/s: it ranks placements, the bench decides.

### Requirements

- A platform QEMU kit built per the platform's QEMU guide
  (`tests/qemu/icache/README.md`): `qemu-system-mips`, `icache.so`,
  `icache-replay`.
- An isolated network namespace: `rootlesskit --net=none`, or else util-linux
  `unshare --user --map-root-user --net` (rootlesskit 1.1.1, on Ubuntu 24.04, has
  no `none` mode). Either needs unprivileged user namespaces;
  `run_replay_campaign.sh` probes before building anything.
- `ip`, `tc`, host `iperf3`, `mksquashfs`, a C++17 compiler with OpenMP and zlib
  (the search engine in `replay-search/` is compiled per run).
- Static Lexra builds of BusyBox and iperf3 for the QEMU guest.
- An idle host during the captures: the guest runs against the wall clock, so another load
  changes how much traffic it carries, and with it the trace. Compare the received bytes of
  each capture with those of an earlier campaign. Search and replay do not depend on the load.
- Several GB of free space on a private local filesystem (compressed traces,
  per-set streams, two kernel builds); check `df -h` before starting.

### Run a campaign

From `32-Kernel/`, one new work directory per line:

```sh
export PLATFORM_SRC="$HOME/rtl8196e-linux"
export QEMU_KIT="$PLATFORM_SRC/tests/qemu/out"
export QEMU=/path/to/qemu-system-mips
work=/mnt/scratch/imem-$(date +%Y%m%d)
scripts/imem/build_replay_flash.sh /path/to/static/busybox /path/to/static/iperf3 "$work-flash.bin"
export STUDY_FLASH="$work-flash.bin"
scripts/imem/run_replay_campaign.sh 6.18 "$work/6.18"
scripts/imem/run_replay_campaign.sh 7.3 "$work/7.3"
```

Add `PLATFORM_UNPINNED=1` when the platform checkout is not at `platform.pin`
(evaluating a platform revision before moving the pin).

`run_replay_campaign.sh <line> <new-dir>` chains:

1. **Empty reference** — `build_kernel.sh vmlinux` with `IMEM_POLICY_DISABLE=1
   IMEM_EMPTY=1 TEXT_LAYOUT_DISABLE=1 VMLINUX_LINK_MAP=1`, the production
   configuration, board and toolchain, zero resident bytes.
2. **Captures** — three TX and one RX iperf3 transfers of `REPLAY_SECONDS`
   (default 20), each from its own boot. `isolated_replay.sh` runs in the
   empty namespace above with a rate-limited TAP link (98 Mbit/s), never on the
   LAN, and calls `capture_replay.py`, which records the platform's RLX1
   trace and checks that replaying the empty placement reproduces the live
   plugin's counters exactly.
3. **Search** — `search_replay.py`: census of the movable `.text.*` input
   sections seen in the traces (structural exclusions: runtime-patched text,
   `exclude.tsv`, unmovable or oversized sections, checked with
   `apply_local_holes.py` on object copies), greedy fill by marginal miss
   reduction per aligned byte, then local exchanges (add, remove, 1↔1, 2↔1,
   1↔2). The final counters are checked against the platform's sequential
   replay. `REPLAY_THREADS` (default 8) and `REPLAY_RX_WEIGHT` (default 0.1)
   tune it. `REPLAY_BASELINE=<policy.tsv>` adds one UDP TX (unlimited rate) and
   one UDP RX (100 Mbit/s offered) capture, weighted by `REPLAY_UDP_TX_WEIGHT`
   and `REPLAY_UDP_RX_WEIGHT` (default 0); the search then needs about 6 GB of
   memory. Output: `search/candidate.tsv`, census, scores, `inputs.json`.
4. **Candidate build and linked replay** — the policy is linked into a real
   image (`candidate.img`); replaying the linked ELF must give exactly the
   miss counts the search predicted.
5. **Smoke test** — the candidate boots under QEMU and completes a TCP transfer.

`build_replay_flash.sh` makes a 16 MiB QEMU-only flash (Lidl partition layout,
SquashFS rootfs with BusyBox and iperf3, everything else erased). It is never a
hardware image.

To compare a candidate with the previous policy on the same traces, build the
previous policy on the campaign's reference tree (`IMEM_POLICY=<old.tsv>
./build_kernel.sh vmlinux`, same `BUILD_TAG=replay`, its own `BUILD_ROOT`) and
replay each capture against it with `python3 $PLATFORM_SRC/tests/qemu/icache/replay.py
<capture> --out $QEMU_KIT --nm <cross>nm --kernel <reference vmlinux> --candidate
<build tree>`. Replay figures of two kernel versions come from different traces:
compare them descriptively, never as one experiment.

### Validate on hardware

Do the offline work before reserving the bench gateway.

1. **Production image** — copy the candidate to `policies/<version>.tsv` (with a
   header: version, sections, occupation, method) and build normally; the
   build's `verify_policy.py`, local-hole and runtime-patch checks must pass.
2. **Release bench** — `scripts/bench_release_iperf3.sh` (11 TX + 11 RX reps)
   from a fresh flash and boot, compared with the previous release's row in
   `32-Kernel/PERFORMANCE.md`. A TX median 2 Mbit/s or more below it is a
   regression; RX must stay above 88; retransmissions must be zero.
3. **Paired confirmation** — for a marginal or uncertain gain,
   `confirm_candidates.sh` against the previous policy rebuilt on the same
   kernel, when it still fits (below).

## Paired confirmation

```sh
scripts/imem/confirm_candidates.sh \
  --candidate imem-work/<version>/production/candidate/kernel.img \
  --incumbent imem-work/<version>/production/incumbent/kernel.img \
  --output imem-work/<version>/confirmation-run1 \
  --expect <version>- 192.168.1.88
```

Six randomized order draws and their six exact reverses are frozen before the
first point (12 rounds, 24 points). Each point flashes and boots the gateway,
waits 45 s, flushes the host's TCP metrics, then records the median of three TX
and three RX measurements. Aggregate results stay sealed until all points are
valid. About 5 minutes per point, 2 hours in all.

The flush needs a narrowly scoped sudoers rule on the host, proved before the
output directory is created or the gateway touched:

```text
<user> ALL=(root) NOPASSWD: /bin/ip tcp_metrics flush all
```

`confirm_results.py` performs the one pre-registered paired analysis: CONFIRMED
needs the 95 % TX interval above zero, mean TX ≥ +0.7 Mbit/s and the RX lower
bound above −0.5 Mbit/s.

A round where both images read far below the band (TX < `ENV_TX_FLOOR`, default
40, or RX < `ENV_RX_FLOOR`, default 60) is a path fault, not a kernel
difference: it is archived under `env-invalid/` and re-measured in the same
order, at most `ENV_MAX_REPLAYS` (2) times (rule shared with
`scripts/bench_history_sweep.sh` through `scripts/bench_env.sh`).
`test_confirm_env_invalid.sh` checks those boundary cases host-only, with the
harness's round loop and a stubbed measurement.

## Safety invariants

- Every patch applies without warning, fuzz or offset.
- References (QEMU traces, hardware profiles) come from an empty I-MEM window.
- Runtime-patched text (`__jump_table`, `__mcount_loc`, static calls,
  alternatives) is never placed in I-MEM.
- Moving a section leaves an equal-size local hole in `.text`, so the rest of
  the SDRAM text keeps its addresses. The local-hole checker compares the
  candidate with the exact empty-window link map; the dynamic-code scanner
  rejects any runtime patch site in the window. A failed check reopens the
  campaign; it is never waived.
- Every reboot used for a measurement is followed by a `dmesg` gate and by
  stopping OTBR, netwatch, button and UART-bridge userland; a surviving process
  aborts the point. Nobody logs into the gateway during a bench.
- A policy is shipped only after the structural checks and the release bench.

## Method 2 — hardware PC profiling (fallback)

The method that selected every policy up to 6.18.66 and 7.3.7. It samples the
program counter at 250 Hz on the gateway itself, so it needs no QEMU, but the
samples are noisy and coverage does not predict throughput well.

```sh
scripts/imem/build_profile_reference.sh <line>     # empty-window profiling image
scripts/imem/capture_profile.sh --expect <version>- --output <capture-dir>   # 2 idle, 2 TX, 2 RX
scripts/imem/analyze_captures.sh <line> <capture-dir>
scripts/imem/build_optimized_candidate.sh <line> <selection-manifest.json>
```

Each script takes the exact version from the platform's `kernel/lines.tsv`.
`analyze_captures.sh` solves an exact knapsack on mean net TX samples plus
`IMEM_RX_WEIGHT` × RX samples (rescaled to the TX total); a bootstrap
byte-retention gate must pass before a candidate is built. `IMEM_MANIFEST`
keeps one manifest per weight.

### Choosing the RX weight

The weight is chosen by rule, not by scanning: `weight_curve.py` shows the
coverage curve offline, two weights are benched (by default 0.1 and 0.25),
each between runs of the incumbent (`screen_candidates.sh build`, then
`screen_candidates.sh bench`), with the criterion fixed before the run
(TX no more than 1 Mbit/s below the incumbent's mean, and at least +1 Mbit/s on
TX or RX; when the incumbent no longer fits, non-regression against the
previous shipped image). A TX-only selection (weight 0) cost 3 Mbit/s of RX on
7.2.8; the shipped weights were 0.1 or 0.25, except 0.5 on 7.2.8. The per-release results are
in the git history of this file and in the CHANGELOG.

## Text placement (link-level pads)

Between two point releases, upstream size changes ahead of the hot path move
every SDRAM-resident hot function by a different amount and change its I-cache
colour (address modulo 8 KiB); on 6.18.45 → 6.18.51 that alone cost 2.1 Mbit/s
TX with identical code and policy. A text layout compensates with
never-executed pad objects inserted in link order, so that chosen zones land
back on known colours.

A layout lives in `layouts/<KERNEL_VERSION>/`: `pads.patch` (pad objects and
Makefile insertions, applied to production builds only, after the policy),
`tracked.tsv` (the hot functions it is about) and `layout.json` (recorded by
`text_layout.py record`: toolchain, `.config` and patch hashes, pad and tracked
function addresses, a hash of the text sequence). Every production build of
that version runs `text_layout.py verify` and fails on any drift.
`TEXT_LAYOUT_DISABLE=1` builds the unpadded baseline, `TEXT_LAYOUT_RECORD=1`
skips the guard for the build `record` reads; switching needs a `clean` build.

No layout applies to a pinned release: the mechanism is dormant.
`layouts/6.18.51/` (+1.8 Mbit/s TX paired) is historical; the 6.18.66 and 7.3.9
layouts (a 7800-byte pad after the Ethernet driver) are in tag v4.9.0. A new one
starts from
`propose_text_pads.py` (old and new production `vmlinux`, link map, TX/RX
profiles; restore old colours for TX-dominant zones, keep the new ones
elsewhere — recolouring `csum_partial`, GRO or `eth_type_trans` buys TX with
RX), then a clean build with the patch as the platform checkout's
`kernel/patches-<line>/zz-*.patch` (never committed there) and
`TEXT_PAD_ROOTS`, `text_layout.py record`, and a paired bench against the
unpadded build. Intra-object shears cannot be padded.
