#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-only
# Offline campaign for one gateway kernel line, using a private QEMU flash.
set -euo pipefail
if [[ $# != 2 || ! $1 =~ ^[0-9]+\.[0-9]+$ ]]; then
    echo "Usage: $0 <kernel-line> <new-work-directory>" >&2
    exit 2
fi
line=$1
work=$(realpath -m "$2")
scripts=$(dirname "$(readlink -f "$0")")
kernel_dir=$(realpath "$scripts/../..")
project=$(realpath "$kernel_dir/../..")
: "${PLATFORM_SRC:?Set PLATFORM_SRC to the tested platform checkout}"
: "${QEMU_KIT:?Set QEMU_KIT to the platform QEMU OUT directory}"
: "${QEMU:?Set QEMU to the tested qemu-system-mips binary}"
: "${STUDY_FLASH:?Set STUDY_FLASH to the disposable study flash template}"
platform=$(realpath "$PLATFORM_SRC")
kit=$(realpath "$QEMU_KIT")
qemu=$(realpath "$QEMU")
flash=$(realpath "$STUDY_FLASH")
cross=${CROSS_COMPILE:-$project/x-tools/mips-lexra-linux-musl/bin/mips-lexra-linux-musl-}
seconds=${REPLAY_SECONDS:-20}
threads=${REPLAY_THREADS:-8}
rx_weight=${REPLAY_RX_WEIGHT:-0.1}
udp_tx_weight=${REPLAY_UDP_TX_WEIGHT:-0}
udp_rx_weight=${REPLAY_UDP_RX_WEIGHT:-0}
# UDP is captured only when it weighs in the search, which then needs the policy to scale it by.
workloads=(TX TX TX RX)
udp=()
if [[ -n ${REPLAY_BASELINE:-} ]]; then
    udp=(--udp-tx-weight "$udp_tx_weight" --udp-rx-weight "$udp_rx_weight" --baseline "$(realpath "$REPLAY_BASELINE")")
    workloads+=(UDP_TX UDP_RX)
elif [[ $udp_tx_weight != 0 || $udp_rx_weight != 0 ]]; then
    echo "UDP weights need REPLAY_BASELINE, the policy to scale them by" >&2
    exit 2
fi
board=${BOARD:-lidl}
# Only the Lidl single-port workload has been characterized in this harness.
[[ $board == lidl ]] || { echo "The QEMU TCP harness requires BOARD=lidl" >&2; exit 2; }
# Captures run in a new, empty network namespace, never on the LAN. Use
# rootlesskit --net=none where it exists; rootlesskit 1.1.1 (Ubuntu 24.04)
# has no "none" network mode, so fall back to util-linux unshare. Probe
# before building anything: the namespace must also grant CAP_NET_ADMIN,
# which a host restricting unprivileged user namespaces denies.
probe=(ip link set lo up)
if command -v rootlesskit >/dev/null && rootlesskit --net=none "${probe[@]}" 2>/dev/null; then
    isolate=(rootlesskit --net=none)
elif unshare --user --map-root-user --net "${probe[@]}" 2>/dev/null; then
    isolate=(unshare --user --map-root-user --net)
else
    echo "Cannot create an isolated network namespace with rootlesskit --net=none or unshare." >&2
    echo "Check that unprivileged user namespaces are allowed on this host." >&2
    exit 2
fi
umask 077
mkdir "$work"
mkdir "$work/build"
cd "$kernel_dir"
# Same build tag in separate roots keeps the local version stamp identical.
reference_root=$work/build/reference
candidate_root=$work/build/candidate
build_args=(BOARD="$board" KERNEL="$line" BUILD_TAG=replay TEXT_LAYOUT_DISABLE=1 VMLINUX_LINK_MAP=1)
env "${build_args[@]}" BUILD_ROOT="$reference_root" IMEM_POLICY_DISABLE=1 IMEM_EMPTY=1 ./build_kernel.sh vmlinux >"$work/reference-build.log" 2>&1
reference=$reference_root/linux-$line-replay-rtl8196e
captures=()
for workload in "${workloads[@]}"; do
    i=${#captures[@]}
    # Count prior option/path pairs rather than relying on a version-specific trace index.
    dest=$work/transfer-$((i/2))-$workload
    direction=${workload#UDP_}
    protocol=()
    [[ $workload == UDP_* ]] && protocol=(--udp)
    "${isolate[@]}" bash "$scripts/isolated_replay.sh" --platform "$platform" --kit "$kit" \
        --kernel "$reference/vmlinux" --qemu "$qemu" --flash "$flash" --nm "${cross}nm" \
        --direction "$direction" "${protocol[@]}" --seconds "$seconds" --out "$dest"
    option=${workload,,}
    captures+=("--${option/_/-}" "$dest")
done
"$scripts/search_replay.py" --platform "$platform" --build "$reference" --kit "$kit" \
    --cross "$cross" --out "$work/search" --threads "$threads" --rx-weight "$rx_weight" "${udp[@]}" "${captures[@]}"
env "${build_args[@]}" BUILD_ROOT="$candidate_root" IMEM_POLICY_DISABLE=0 \
    IMEM_POLICY="$work/search/candidate.tsv" IMAGE_OUT="$work/candidate.img" ./build_kernel.sh >"$work/candidate-build.log" 2>&1
candidate=$candidate_root/linux-$line-replay-rtl8196e
for capture in "$work"/transfer-*; do
    python3 "$platform/tests/qemu/icache/replay.py" "$capture" --out "$kit" \
        --nm "${cross}nm" --kernel "$reference/vmlinux" --candidate "$candidate" >"$capture/linked-replay.json"
done
# Confirm measured misses match the search's linked-policy prediction.
python3 - "$work" <<'PY'
import csv,json,sys
from pathlib import Path
work=Path(sys.argv[1])
meta=json.loads((work/'search/inputs.json').read_text())
with (work/'search/local.csv').open() as stream:
    last=list(csv.DictReader(stream))[-1]
for i,capture in enumerate(meta['captures']):
    report=json.loads((Path(capture['directory'])/'linked-replay.json').read_text())
    if report['candidate']['k_miss']!=int(last[f'misses{i}']):
        raise SystemExit(f"linked replay mismatch: {capture['directory']}")
PY
"${isolate[@]}" bash "$scripts/isolated_replay.sh" --platform "$platform" --kit "$kit" \
    --kernel "$candidate/vmlinux" --qemu "$qemu" --flash "$flash" --nm "${cross}nm" \
    --direction TX --seconds 1 --functional-only --out "$work/candidate-smoke"
printf 'Candidate image: %s\nPolicy: %s\nHardware confirmation pending.\n' "$work/candidate.img" "$work/search/candidate.tsv"
