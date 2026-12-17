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

## Safety invariants

- Every patch must apply without warning, fuzz or offset.
- Profiling uses an empty I-MEM window and the in-kernel 250 Hz PC sampler.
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

## Campaign outline

Build the empty profiling reference:

```sh
scripts/imem/build_profile_reference.sh 6.18
scripts/imem/build_profile_reference.sh 7.3
```

Capture two idle, two TX and two RX profiles with
`capture_profile.sh`, then decode and solve them with
`analyze_captures.sh`. By default (`IMEM_RX_WEIGHT=0`) the exact knapsack
objective is mean net TX samples, but both shipped policies were selected with
an RX weight (6.18.62: `0.1`, 7.3.3: `0.25`; see the policy headers). The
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
`layouts/6.18.66/` and `layouts/7.3.9/` hold the same single 7800-byte pad,
linked right after the Ethernet driver (`drivers/net/pad_eth.S`). Ethernet
driver 2.25 grew `rtl8196e_main.o` by 252 bytes, which moved the whole
network stack off its previous colours and cost about 2 Mbit/s TCP TX on a
paired 6.18.66 bench; driver 2.26, with its second interface off, grew the
driver's text by another 140 bytes. 252 + 140 + 7800 = 8192 puts every
function after the driver back on its old colour. The functions inside the driver keep their new
addresses (GCC orders them by call graph; a pad cannot reach them). On 7.3.9
the pad also pushes the end of the text past the old window, so the I-MEM
window moves from 0x80348000 to 0x8034c000, with the same policy.
`layouts/6.18.51/` is historical.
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
