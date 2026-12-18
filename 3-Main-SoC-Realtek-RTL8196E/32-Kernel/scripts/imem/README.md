# RTL8196E I-MEM placement: the gateway's campaign

The kernel places nothing in the 16 KiB I-MEM window by itself: the gateway
chooses what goes there, on its own bench, for each pinned point release, and
ships that choice as a **policy**. The mechanism, the build contract, the
policy format and the Python tools belong to the platform repository
rtl8196e-linux, and are documented in its `kernel/imem/README.md`; this
directory holds the gateway's side.

## Who does what

| | rtl8196e-linux (`PLATFORM_SRC`) | This directory |
|---|---|---|
| Mechanism | I-MEM window, relink with local holes, safety gates of the build | — |
| Formats | policy (`write_policy.py`, `verify_policy.py`), text layout (`text_layout.py`) | the shipped files: `policies/<version>.tsv`, `layouts/<version>/` |
| Tools | `profile_decode.py`, `select_profile.py`, `weight_curve.py`, `write_policy.py`, `apply_local_holes.py`, `check_local_holes.py`, `scan_dynamic_code.py`, `verify_policy.py`, `text_layout.py`, `propose_text_pads.py`, `confirm_results.py`, `exclude.tsv` | the campaign scripts that drive them: `build_profile_reference.sh`, `capture_profile.sh`, `analyze_captures.sh`, `build_optimized_candidate.sh`, `screen_candidates.sh`, `confirm_candidates.sh` |
| Measurement | — | captures on the bench gateway, release and paired benches, the RX weight, the promotion decision, the results table below |
| Build | `kernel/build_kernel.sh` applies whatever policy it is given | `../../build_kernel.sh` passes `policies/` and `layouts/`; a version without a policy builds with an empty window |

Tool names below without a path are the platform's, in `$PLATFORM_SRC/kernel/imem/`.

Before a campaign:

- `PLATFORM_SRC` names the rtl8196e-linux checkout; every script here requires
  it. A campaign usually runs on a platform commit not yet pinned, so the
  builds also need `PLATFORM_UNPINNED=1`; no image built that way is shipped.
- The scripts take the Lexra toolchain on PATH, or else the one in the
  repository's `x-tools/`, as the build does.
- The bench gateway runs our firmware, with `iperf3` in `/userdata/usr/bin`.

Generated references, raw profiles, candidates and benchmark results live below
`imem-work/` and are deliberately ignored by git: archive them (with a
`SHA256SUMS`) before any `clean` or worktree removal.

The procedure starts from an empty 16 KiB I-MEM window. It does not inherit a
previous release's function list. The previous production policy is rebuilt on
the new kernel only as the independent confirmation baseline.

## Fixed-trace QEMU optimization

The preferred way to explore new placements is to record the gateway's workload
on an empty-window kernel, replay it offline with alternative placements, and
confirm the resulting selection on hardware. The platform supplies the QEMU
model, I-cache plugin, replay and ELF placement checks starting with
[rtl8196e-linux v1.3.0](https://github.com/jnilo1/rtl8196e-linux/tree/v1.3.0).
See its [QEMU replay guide](https://github.com/jnilo1/rtl8196e-linux/blob/v1.3.0/tests/qemu/icache/README.md)
for the build and capture interfaces. The gateway owns the TCP workload,
search objective, candidate policies and hardware validation.

The shipped policies of both pinned releases come from this method (campaigns of
2026-12-18 on platform v1.3.0, release benches in the CHANGELOG):

| Policy | Sections | Occupation | TCP TX / RX (Mbit/s) | Previous shipped image |
|---|---:|---:|---|---|
| `policies/6.18.68.tsv` | 141 | 15,868 B | 87.0 / 93.8 | v4.9.0 6.18.66: 83.7 / 93.7 |
| `policies/7.3.9.tsv` | 141 | 15,872 B | 88.7 / 93.6 | v4.9.0 7.3.9: 83.0 / 93.0 |

Run it independently for each line, and again for a new point release,
configuration or toolchain.

### 1. Freeze an empty reference for each kernel

Use the gateway's actual kernel configuration, toolchain and board. Record
platform and gateway revisions (including local changes), the board, compiler,
configuration, exact point release, workload and emulator version. Keep I-MEM
support enabled, with zero resident bytes and no text padding. Use disposable
build directories outside the production image slots.

Run from `32-Kernel/`, with `PLATFORM_SRC` pointing to the tested platform
checkout. When it is not at `platform.pin` (a platform revision evaluated
before the pin moves), the builds also need `PLATFORM_UNPINNED=1`.

```sh
export PLATFORM_SRC="$HOME/rtl8196e-linux"
work=$(mktemp -d)
for line in 6.18 7.3; do
  BOARD=lidl KERNEL="$line" BUILD_ROOT="$work/build" BUILD_TAG=empty \
    IMEM_POLICY_DISABLE=1 IMEM_EMPTY=1 TEXT_LAYOUT_DISABLE=1 VMLINUX_LINK_MAP=1 \
    ./build_kernel.sh vmlinux
done
```

Verify `__iram == __iram_tail` in each `System.map`. Preserve the reference
ELF, `.config`, `System.map`, `vmlinux.unstripped.map`, object files and hashes.
The platform's stock QEMU test configuration is useful for smoke tests. The
performance search must use the gateway reference ELF and its TCP workload.

### 2. Capture and validate the workload

Prepare the firmware-specific QEMU guest environment and isolated TAP network
with a Linux TCP peer. Use consistent iperf3 payload, direction, duration,
warm-up and guest settings across captures. Record idle and boot activity,
multiple TX transfers and RX transfers, and receiver byte counts. Retain the
user instruction fetches because they also occupy I-cache lines. Use separate
work directories and traces for the two kernels.

Use the platform's QEMU build and `tests/qemu/icache/build.sh` and run
`test_replay.py`. The stock `capture.py --trace` with its ping workload is a
smoke test. `--kernel` accepts a specific reference ELF, and `--out` can select
a compatible guest initramfs. The default capture uses slirp. For the TCP search
use the isolated TAP harness in `capture_replay.py` and `isolated_replay.sh`
(see the automated campaign below).
Verify that replay of the unmodified empty placement reproduces the live
plugin's counters exactly, including user accesses and the warmed cache state.
Keep transfer boundaries and normalize kernel misses by receiver MiB in each
direction. Reacquire a trace if the workload or reference changes.

### 3. Generate the eligible section pool

Enumerate linked `.text.*` input sections using the object's ELF section table
and the reference link map. Identify sections by `(object path, section name)`;
record their address, size and ELF alignment, and match the executed addresses
in the traces. Include all observable eligible sections, including RX-only
sections and previous residents. Neither the old I-MEM policy nor the original
40 tracked function names define the pool. Exclude runtime-patched text,
explicit `exclude.tsv` entries, unsupported section groups, ambiguous or
unmovable sections and sections exceeding the budget. Verify relocation with
`apply_local_holes.py` on object copies and retain the rejection reasons.

The usable budget is **15,872 bytes**, including alignment gaps. Structural
eligibility precedes the activity filter. The measured Lidl inventories for
v1.3.0 (GCC 15.2.0) illustrate why the lists are kernel-specific.

| Kernel | Structurally eligible | Unique to line | Old C sections retained |
|---|---:|---:|---:|
| 6.18.68 | 14,836 | 674 | 138/138 |
| 7.3.9 | 15,135 | 973 | 124/138 |

Of the 14,162 common keys, 2,140 changed size. Even a matching section name
can refer to substantially different code. The old 138-section C policy fits
6.18.68 at 15,732 bytes, but `prep_compound_page` shrank to a 20-byte wrapper
and delegates work to `__prep_compound_page`. Generate the new pool from the
new trace and reference instead of treating the old list as mandatory.

### 4. Search the placement offline

Use the two-way, 512-set, 16-byte-line LRU model supplied by the platform.
For the initial search use the experimentally tested objective:

```text
J(S) = mean(TX kernel misses / receiver MiB)
     + 0.1 * mean(RX kernel misses / receiver MiB)
```

The RX weight of 0.1 is the starting setting from the 6.18.66 experiment.
Record it alongside the direction-specific scores and reconsider it based on
RX performance. It weights miss counts, whereas the older profile method
weights PC samples. Start with `S` empty, and for each candidate evaluate the
actual change in the replay objective if its section is moved into I-MEM.

1. Rank positive marginal reductions per additional aligned byte. Add the
   best fitting section and recompute marginal gains on the affected cache
   sets. Keep the order and actual aligned occupation.
2. Refine the greedy solution with additions, removals and exchanges (one
   for one, two for one and one for two), retaining improvements that fit.
   Score shortlisted exchanges by replaying their combined effects. The
   heuristic does not guarantee a global optimum.
3. Cross-check optimized replay against full sequential replay at representative
   steps and for the final placement. Evaluate TX and RX separately on further
   traces, and record variation. Retain the incumbent as a comparison when
   it can be rebuilt on the same release.
4. Emit the ordered `object<TAB>section` policy, section census, scores,
   alignment-aware occupation, objective and search settings. Preserve the
   trace and reference hashes, plus the selected policy digest.

Use the replay result to rank policies. The model omits hardware refill costs,
D-cache, DMA, CPU cycle costs and placement-dependent timing feedback. It has
no calibrated conversion from saved misses to Mbit/s.

### 5. Build and independently verify the candidate

Build with the same configuration, board, source and toolchain using a fresh
build tag. Keep padding disabled during the placement comparison. Given an
absolute `policy` path and one of the `line` values above:

```sh
BOARD=lidl KERNEL="$line" BUILD_ROOT="$work/build" BUILD_TAG=trial \
  IMEM_POLICY="$policy" TEXT_LAYOUT_DISABLE=1 VMLINUX_LINK_MAP=1 \
  IMAGE_OUT="$work/candidate-$line.img" ./build_kernel.sh
```

Check the linked `.imem-policy-report.json`, order, size and alignment of
all sections, local holes, runtime patch exclusions, window occupation and
text symbol locations against the empty reference. Replay with the platform's
`replay.py --candidate` using the exact reference ELF and compatible trace
format. Compare the linked result to the search prediction. Boot the candidate
in QEMU, verify networking and perform functional smoke tests. Generate a
separate candidate for each kernel line.

### 6. Confirm and promote on hardware

Perform the offline work before reserving the bench gateway. Compare each
candidate with the incumbent rebuilt on the same kernel and configuration,
if it fits. Include the currently deployed image in the release comparison
when it differs from that baseline. Follow the quiescing, dmesg and hardware
counter checks below, and restore the original image after experimental runs.
Record paired TX and RX receiver rates, retransmissions, driver errors/drops
and confidence intervals. Check the existing release criteria and use the
full paired confirmation for uncertain gains. Any text padding is a separate
experiment with a separate comparison. Promote only the confirmed ordered
policy to `policies/<exact-version>.tsv` and record results in `PERFORMANCE.md`.
Build and validate the supported board/kernel combinations before release.

### Reproduction notes and current evidence

The first search used Linux 6.18.66 with 2,609 observed structurally eligible
sections. Candidate C selected 138 sections occupying 15,872 bytes, including
59 of the old 89 resident sections. Against the unpadded incumbent U, modelled
TX misses fell by 14.26–15.20% and RX misses by 1.90–2.75% across the source
trace means. The four-pair hardware screen found +4.496 Mbit/s TX (95% interval
+3.473 to +5.520) and −0.104 Mbit/s RX (−0.364 to +0.156). It was not shipped:
6.18 moved to 6.18.68, searched with the automated campaign below.

### Run the automated campaign

`run_replay_campaign.sh` orchestrates the empty reference, isolated TCP
captures (three TX and one RX, each from its own boot), census, greedy and
exchange search, candidate build, linked-policy replay check and a candidate
TCP smoke test. The same
entry point accepts either line. Each campaign uses a new directory, and
leaves a proposed image for subsequent hardware confirmation. It requires
`ip`, `tc`, host iperf3, a C++17 compiler with OpenMP and zlib, and a working
platform QEMU kit with `icache.so` and `icache-replay`. Captures run in an
empty network namespace, created with `rootlesskit --net=none` or, where
rootlesskit lacks that mode (1.1.1 in Ubuntu 24.04) or is absent, with
util-linux `unshare --user --map-root-user --net`. Either way the host must
allow unprivileged user namespaces; the script checks this before building.
Allow substantial scratch disk space for the compressed traces, temporary
per-set streams and both kernel builds. Use a private, local filesystem.

The gateway production configuration boots a SquashFS rootfs from SPI flash.
Use a private study flash template or generate one from static Lexra BusyBox
(with `sh`, `ip`, `mount`, `sleep`, `uname` and the usual basic applets) and
iperf3 binaries. `build_replay_flash.sh` uses `mksquashfs` and creates a 16 MiB
QEMU-only image with a Lidl rootfs and no device data. It is never a hardware
firmware image. Each capture makes its own copy and deletes the copy on
successful completion.

From `32-Kernel/`, after preparing the platform kit following its QEMU guide:

```sh
export PLATFORM_SRC="$HOME/rtl8196e-linux"
# export PLATFORM_UNPINNED=1  # only when PLATFORM_SRC is not at platform.pin
export QEMU_KIT="$PLATFORM_SRC/tests/qemu/out"
export QEMU="$PLATFORM_SRC/tests/qemu/qemu-src/build/qemu-system-mips"
work=$(mktemp -d)
scripts/imem/build_replay_flash.sh /path/to/lexra/busybox \
  /path/to/lexra/iperf3 "$work/flash.bin"
export STUDY_FLASH="$work/flash.bin"
scripts/imem/run_replay_campaign.sh 6.18 "$work/6.18"
scripts/imem/run_replay_campaign.sh 7.3 "$work/7.3"
```

`REPLAY_SECONDS` (default 20), `REPLAY_THREADS` (default 8), and
`REPLAY_RX_WEIGHT` (default 0.1) configure exploratory runs. Short transfers
are useful for validating the pipeline only. For an existing set of captures,
run `search_replay.py --help` for the explicit reference, kit, TX and RX
capture arguments; the search accepts any positive number of transfers in
each direction and validates each reference digest and live counter set.
The parser supports the platform's RLX1 format, including sections that share
a cache line. Cache state is retained between boot and transfer and reset
between independent captures. The search also checks its final counters
against the platform's sequential replay executable. Output is experimental
until the linked image is checked and the hardware comparison passes.

The original experimental prototype and its traces remain in the private study archive. The
refactored engine's full per-set replay reproduced the original measured
miss counts for the empty, greedy and final C policies on its archived
continuous stream. This checks counter equivalence; the new capture harness
uses separate boots per transfer and does not claim to recreate the old
trace or reproduce its selection under a different workload.
The 2026-12-18 campaigns (three 20-second TX and one RX capture per kernel,
each from its own boot, RX weight 0.1, unpadded text) compared each new
release's empty window, previous policy and optimized candidate on the same
traces. Kernel I-cache misses per receiver MiB:

| Placement | TX mean | RX |
|---|---:|---:|
| 6.18.68 empty | 277,996 | 213,216 |
| 6.18.68 optimized (141 sections, 15,868 B) | 153,132 | 135,370 |
| 7.3.9 empty | 265,138 | 274,007 |
| 7.3.9 previous policy (101 sections, 15,868 B) | 167,857 | 150,434 |
| 7.3.9 optimized (141 sections, 15,872 B) | 141,313 | 143,839 |

The 6.18.66 policy needs 15,996 bytes on 6.18.68 and does not fit. On 7.3.9
the candidate saves 15–17 % of the previous policy's TX misses on every
transfer and 4.4 % of its RX misses; on hardware, three paired rounds gave
+4.7, +4.8 and +4.9 Mbit/s TCP TX with RX unchanged. Replaying each linked
candidate reproduced the search's final counters exactly, and both passed the
policy, local-hole and runtime-patch checks and the QEMU TCP smoke test. The
search outputs (policies, census, scores, inputs) and the linked-replay checks
are archived privately; the raw traces and reference builds were not kept, so
reproducing a campaign means running `run_replay_campaign.sh` again, captures
included. The profile scripts below remain as the fallback method.

## Safety invariants

- Every patch must apply without warning, fuzz or offset.
- Use an empty I-MEM window for reference captures. Hardware PC profiling
  uses the in-kernel 250 Hz sampler.
- Runtime-patched text (`__jump_table`, `__mcount_loc`, static calls and
  alternatives when present) is excluded from I-MEM.
- Moving a selected input section leaves an equal-size local hole in `.text`.
  The invariant checker compares the candidate against the exact empty-window
  production link map.
- Every reboot used for performance testing is followed by a `dmesg` gate and
  by stopping OTBR, netwatch, button and UART-bridge userland. A surviving
  process or an armed in-kernel UART bridge aborts the point.
- Raw selection output becomes a production policy only after structural
  checks and the standard 11-run release benchmark pass. A 12-round paired
  comparison is reserved for marginal candidates or causal measurement.

## Hardware profiling campaign (fallback method)

Build the empty profiling reference:

```sh
scripts/imem/build_profile_reference.sh 6.18
scripts/imem/build_profile_reference.sh 7.3
```

Capture two idle, two TX and two RX profiles with
`capture_profile.sh`, then decode and solve them with
`analyze_captures.sh`. By default (`IMEM_RX_WEIGHT=0`) the exact knapsack
objective is mean net TX samples, but every policy this method shipped was selected with
an RX weight (6.18.62 and 6.18.66: `0.1`, 7.3.3 and 7.3.7: `0.25`). The
bootstrap byte-retention gate must pass before a candidate may be built.

`IMEM_RX_WEIGHT=<w>` adds RX coverage to that objective, with the RX samples
rescaled to the TX total, so `w` values one percent of RX coverage at `w`
percent of TX coverage; `0` (the default) is the TX-only selection.
`IMEM_MANIFEST=<path>` keeps one manifest per weight when several are compared.
A TX-only selection leaves the RX-hot code (`csum_partial`, the driver RX poll,
GRO) out of the window: on 7.2.8 it covered 69 % of TX samples but only 56 % of
RX samples and cost 3 Mbit/s of TCP RX. The deployed gateways receive far more
than they send, so RX is not traded away for TX.

### Choosing the RX weight

The weight is chosen by a fixed rule, not by scanning. Each benched weight costs
a build and a paired bench, the TX median moves by about 1 Mbit/s from bench to
bench, and the best of many noisy weights overstates its own gain.

1. Offline curve, no bench: `weight_curve.py <manifest> [--policy <incumbent.tsv>]`
   re-solves the exact knapsack over a grid of weights and prints the TX and RX
   coverage of each selection. The curve is a step then a slow tail: most of the
   RX coverage arrives with the first small weight (`csum_partial` enters).
2. Two candidates only: the tool suggests `0.1` and `0.25` when the step is
   already reached at `0.1`, otherwise the first weight that reaches it and the
   next one. Produce each manifest with `IMEM_RX_WEIGHT` and `IMEM_MANIFEST`,
   then build the candidates:

   ```sh
   for w in 0.1 0.25; do
     IMEM_RX_WEIGHT=$w IMEM_MANIFEST=imem-work/6.18.68/profile-captures/selection-manifest-w$w.json \
       scripts/imem/analyze_captures.sh 6.18 imem-work/6.18.68/profile-captures
   done
   scripts/imem/screen_candidates.sh build 6.18 \
     imem-work/6.18.68/profile-captures/selection-manifest-w0.1.json \
     imem-work/6.18.68/profile-captures/selection-manifest-w0.25.json
   ```

   Each candidate lands in `imem-work/<version>/w<weight>/`: the hole-invariant
   check (`build_optimized_candidate.sh`), the policy (`write_policy.py`) and
   the production image built with it, with their `SHA256SUMS`.
3. Paired bench in one session, each candidate between two runs of the
   incumbent policy, criterion fixed before the run: TX median no more than
   1 Mbit/s below the incumbent's mean, and at least +1 Mbit/s on TX or RX.
   Otherwise the incumbent stays.
   When the incumbent no longer fits the window on the new release (upstream
   growth of its sections), there is no incumbent to keep: the reference runs
   are the previous release's shipped image, and the criterion is
   non-regression only (TX no more than 1 Mbit/s and RX no more than 1 Mbit/s
   below the reference mean; the higher TX wins, then the smaller weight).
   `screen_candidates.sh bench --reference <image> --output <dir> <gateway>
   <candidate-dir>...` runs the session (reference, candidate, reference, ...,
   each from flash and boot, uname and dmesg gates) and writes
   `<dir>/SUMMARY.tsv`; the criterion is applied by reading it.
4. A marginal winner (a gain just above 1 Mbit/s) may be confirmed with
   `confirm_candidates.sh` before a release.

Coverage does not predict throughput, especially on 6.18: on 6.18.54, `w = 0.5`
matched the incumbent's TX coverage and still lost 2.3 Mbit/s of TCP TX against
it. A policy carried across a line switch can fit the window and pass the
structural gate yet cost TX: the 7.2.8 policy on 7.3.3 lost 3.2 Mbit/s against
7.2.8, paired, and the 7.3.3 re-selection recovered it. Results so far:

| Line | Weight | TCP TX | TCP RX | Verdict |
|---|---:|---:|---:|---|
| 7.2.8 | 0 | 86.2 | 90.7 | RX regression |
| 7.2.8 | 0.25 | 86.3 | 93.6 | tie with 0.5 |
| 7.2.8 | 0.5 | 86.4 | 93.7 | shipped |
| 6.18.54 | incumbent (6.18.45 selection) | 82.8 | 92.6 | mean of three runs |
| 6.18.54 | 0.1 | 82.8 | 93.7 | shipped |
| 6.18.54 | 0.5 | 80.5 | 93.4 | TX regression |
| 6.18.62 | reference (6.18.54 image) | 83.5 | 93.7 | mean of three runs |
| 6.18.62 | 0.1 | 83.5 | 93.6 | shipped |
| 6.18.62 | 0.25 | 83.1 | 93.7 | passes, lower TX |
| 7.3.3 | carried 7.2.8 policy | 83.7 | 93.8 | TX regression |
| 7.3.3 | reference (7.2.8 image) | 86.9 | 93.6 | mean of four runs |
| 7.3.3 | 0.1 | 85.6 | 93.3 | lower TX |
| 7.3.3 | 0.25 | 86.5 | 93.3 | shipped |
| 6.18.66 | reference (6.18.62 image) | 84.3 | 93.6 | mean of three runs |
| 6.18.66 | 0.1 | 85.1 | 93.7 | shipped |
| 6.18.66 | 0.25 | 83.7 | 93.0 | passes, lower TX |
| 7.3.7 | reference (7.3.3 image) | 86.1 | 93.4 | mean of three runs |
| 7.3.7 | 0.1 | 85.1 | 91.0 | RX regression |
| 7.3.7 | 0.25 | 86.4 | 93.0 | shipped |

Build the production-layout candidate from the resulting manifest:

```sh
scripts/imem/build_optimized_candidate.sh 6.18 \
  imem-work/6.18.54/profile-captures/selection-manifest.json
```

Run the standard release benchmark on the exact candidate. It uses 11 TX and
11 RX repetitions so each reported median is an observed run. A large-margin
candidate may take the bounded fast path (a manual rule, not enforced by any
script) when TX is at least 80 Mbit/s, RX at
least 90 Mbit/s, retransmissions and hard counters remain zero, and both
`dmesg` gates pass. The exact policy is then recorded under `policies/` and is
automatically applied by normal production builds of that kernel release.

For a marginal result, or when a precise causal estimate is wanted, compare the
candidate (`C`) with the previous production policy rebuilt on the same kernel
(`I`):

```sh
scripts/imem/confirm_candidates.sh \
  --candidate imem-work/6.18.54/production/candidate/kernel.img \
  --incumbent imem-work/6.18.54/production/incumbent/kernel.img \
  --output imem-work/6.18.54/confirmation-run1 \
  --expect 6.18.54- 192.168.1.88
```

This optional confirmation freezes six randomized order draws and their six exact
reverses before the first point. Each of the 24 points reboots and flashes the
gateway, flushes host TCP metrics, then records the median of three TX and three
RX measurements. Aggregate results remain sealed until all points are valid.

Confirmation requires a narrowly scoped host sudoers rule for:

```text
/bin/ip tcp_metrics flush all
```

The harness proves this permission before creating the output directory or
touching the gateway. It never falls back to a run without the flush.

`confirm_results.py` performs the one pre-registered paired analysis. A
candidate is confirmed only when the 95% TX interval excludes zero, mean TX is
at least +0.7 Mbit/s, and the RX lower bound remains above -0.5 Mbit/s.

## Structural equivalence

Decided by the platform's tools, never by visual review: see "Structural
equivalence" in the platform's `kernel/imem/README.md`. A failed check reopens
the campaign; it cannot be waived.

## Text placement (link-level pads)

Between two point releases the hot functions that stay in SDRAM can all change
I-cache colour at once, because upstream size changes earlier in the link move
them by different amounts. On 6.18.45 → 6.18.51 that alone cost 2.1 Mbit/s TX
with identical hot code and an identical I-MEM policy (see the 6.18.51 entry
of the [CHANGELOG](../../../CHANGELOG.md)). A **text layout** (pad objects,
never executed) puts them back on chosen colours; the mechanism, the files of a
layout and the build guard are described in "Text placement" in the
platform's `kernel/imem/README.md`.

The gateway's layouts live under `layouts/<KERNEL_VERSION>/`.
No layout is recorded for the pinned 6.18.68 and 7.3.9: their policies were
searched and benched on unpadded text, and the replay already scores the real
addresses of the SDRAM-resident code. The last layouts, for 6.18.66 and 7.3.9
with the previous policies (one 7800-byte pad after the Ethernet driver,
restoring the network stack's colours after driver 2.25 and 2.26 grew), are in
the v4.9.0 tree.
`TEXT_LAYOUT_DISABLE=1` builds the unpadded kernel (the comparison baseline);
`TEXT_LAYOUT_RECORD=1` skips the guard for the build that `record` will read.

Proposing a layout for a new release is `propose_text_pads.py` — a proposal,
never an acceptance: it compares the two production `vmlinux`, reads the link
map for object ownership, classifies each zone by its TX/RX sample ratio
(default: restore the old colours when TX/RX ≥ 2, keep the new ones
otherwise — the 6.18.51 lesson is that recolouring `csum_partial`, GRO and
`eth_type_trans` buys TX with RX), and writes `proposal.json` + a candidate
`pads.patch`. Then: clean build with the patch under the platform checkout's `kernel/patches-<line>/zz-*.patch` (never committed there)
and `TEXT_PAD_ROOTS`, `text_layout.py record` (which refuses references into
pads), colour check, and a paired bench against the unpadded build
(`bench_history_sweep.sh`, then `confirm_candidates.sh` before shipping).
The sweep flags a round where *every* image reads far below the band at once
(TX < `ENV_TX_FLOOR`, default 40, or RX < `ENV_RX_FLOOR`, default 60) as
`env-invalid`: a path fault, not a kernel difference. Its rows are tagged in
`sweep.tsv`, archived in `env-invalid.tsv`, excluded from the analysis, and
the round is replayed with the same order (at most `ENV_MAX_REPLAYS`, 2).
`confirm_candidates.sh` applies the same rule (shared `scripts/bench_env.sh`)
per round of candidate + incumbent: an invalid round is archived under
`env-invalid/` with its raw logs and dmesg, re-measured in the same order,
and only the 24 valid points reach `confirm_results.py`, which itself refuses
any point under the floors recorded in `protocol.txt`. The boundary cases
(one replay, replays exhausted, a single image under the floor) are covered
host-only by `test_confirm_env_invalid.sh`, which runs the harness's round
loop verbatim with a stubbed measurement.
Intra-object shears (upstream code changed between two hot functions of one
file) are reported and cannot be padded; leave them.

Known knobs: `--delta-rule weighted|first` (which delta an object with two
takes), `--group-by delta|object`, `--tx-rx-ratio`, `--min-share`.
