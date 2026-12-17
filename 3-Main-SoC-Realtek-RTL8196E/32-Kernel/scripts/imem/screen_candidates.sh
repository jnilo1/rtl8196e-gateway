#!/bin/bash
# Weighted I-MEM re-selection: build the candidate images, then bench them
# paired against a reference image in one session (README.md, "Choosing the
# RX weight", step 3). The I-MEM tools (Python) come from the platform
# repository, rtl8196e-linux, the checkout build_kernel.sh builds from.
#
#   screen_candidates.sh build <line> <selection-manifest.json>...
#       For each manifest (one per RX weight, from analyze_captures.sh with
#       IMEM_RX_WEIGHT and IMEM_MANIFEST): the hole-invariant candidate
#       (build_optimized_candidate.sh), the policy (the platform's
#       write_policy.py) and the production image built with it. Each lands in
#       imem-work/<version>/<name>/ with kernel.img, vmlinux, policy.tsv and
#       SHA256SUMS; <name> is the manifest's name without "selection-manifest-"
#       and ".json" (w0.1 for selection-manifest-w0.1.json). Nothing is flashed.
#
#   screen_candidates.sh bench --reference <kernel.img> --output <dir> \
#           <gateway-ip> <candidate-dir>...
#       Flashes and benches, each from a fresh boot: reference, candidate 1,
#       reference, candidate 2, ..., reference. Every point passes the uname
#       and dmesg gates, then runs bench_release_iperf3.sh (which quiesces the
#       radio and userland itself). Ends with <dir>/SUMMARY.tsv. The gateway is
#       left on the last reference image.
#
# The verdict is not computed here: the criterion is fixed in README.md before
# the run and applied by whoever reads SUMMARY.tsv.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
KERNEL_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
SOC_DIR="$(cd "$KERNEL_DIR/.." && pwd)"
: "${PLATFORM_SRC:?PLATFORM_SRC must name the rtl8196e-linux checkout}"
IMEM_TOOLS="$PLATFORM_SRC/kernel/imem"

usage() {
	sed -n '2,24p' "$0" | sed 's/^# \{0,1\}//'
}

stamp() { echo "$(date '+%F %T') $*"; }

line_version() {
	awk -F '\t' -v l="$1" '!/^#/ && $1 == l {print $2; exit}' "$PLATFORM_SRC/kernel/lines.tsv"
}

do_build() {
	[ $# -ge 2 ] || { usage >&2; exit 2; }
	local line=$1; shift
	local version
	version="$(line_version "$line")"
	[ -n "$version" ] || { echo "unknown line $line in $PLATFORM_SRC/kernel/lines.tsv" >&2; exit 2; }
	local work="$KERNEL_DIR/imem-work/$version" manifest name dir
	for manifest in "$@"; do
		manifest="$(realpath "$manifest")"
		name="$(basename "$manifest" .json)"; name="${name#selection-manifest-}"
		[ "$name" != selection-manifest ] || name=w0
		dir="$work/$name"
		[ ! -e "$dir" ] || { echo "$dir exists; move it away first" >&2; exit 1; }
		stamp "$name: hole-invariant candidate"
		"$SCRIPT_DIR/build_optimized_candidate.sh" "$line" "$manifest"
		mkdir -p "$dir"
		mv "$work/production" "$dir/optimized"
		python3 "$IMEM_TOOLS/write_policy.py" "$manifest" --release "$version" --out "$dir/policy.tsv"
		stamp "$name: production image"
		( cd "$KERNEL_DIR" && IMEM_POLICY="$dir/policy.tsv" IMAGE_OUT="$dir/kernel.img" \
			KERNEL="$line" ./build_kernel.sh clean )
		cp "$KERNEL_DIR/linux-$line-rtl8196e/vmlinux" "$dir/vmlinux"
		( cd "$dir" && sha256sum kernel.img vmlinux policy.tsv > SHA256SUMS )
		stamp "$name: $dir ($(head -c 12 "$dir/SHA256SUMS"))"
	done
}

do_bench() {
	local reference="" output=""
	while [ $# -gt 0 ]; do
		case "$1" in
			--reference) reference="$(realpath "$2")"; shift 2 ;;
			--output) output="$2"; shift 2 ;;
			-h|--help) usage; exit 0 ;;
			*) break ;;
		esac
	done
	[ -n "$reference" ] && [ -n "$output" ] && [ $# -ge 2 ] || { usage >&2; exit 2; }
	local gw=$1; shift
	local c
	for c in "$@"; do
		[ -f "$c/kernel.img" ] && [ -f "$c/policy.tsv" ] && [ -f "$c/SHA256SUMS" ] ||
			{ echo "$c: not a candidate directory (kernel.img, policy.tsv, SHA256SUMS)" >&2; exit 2; }
		( cd "$c" && sha256sum --quiet -c SHA256SUMS ) || { echo "$c: SHA256SUMS mismatch" >&2; exit 1; }
	done
	[ ! -e "$output" ] || { echo "$output exists" >&2; exit 1; }
	mkdir -p "$output"
	output="$(realpath "$output")"
	local log="$output/progress.log"
	sha256sum "$reference" > "$output/reference.sha256"
	local ssh=(ssh -o BatchMode=yes -o ConnectTimeout=8 "root@$gw")
	export RTL8196E_IP="$gw" IPERF3_BIN="${IPERF3_BIN:-/userdata/usr/bin/iperf3}"
	local ref_release=""
	printf 'label\timage_sha256\trelease\ttcp_rx\ttcp_tx\n' > "$output/SUMMARY.tsv"

	point() { # label image
		local label=$1 image=$2 release results rx tx
		stamp "$label: flash $image" | tee -a "$log"
		( cd "$SOC_DIR" && ./flash_remote.sh -y --image "$image" kernel "$gw" ) \
			> "$output/flash-$label.log" 2>&1 || { stamp "FAIL flash $label" | tee -a "$log"; exit 1; }
		for _ in $(seq 1 60); do "${ssh[@]}" true 2>/dev/null && break; sleep 3; done
		sleep 60
		release="$("${ssh[@]}" uname -r)"
		"${ssh[@]}" dmesg > "$output/dmesg-$label.txt"
		if grep -Eiq 'WARNING:|BUG:|Oops:|Kernel panic|can.t patch jump_label' "$output/dmesg-$label.txt"; then
			stamp "FAIL dmesg gate $label ($release)" | tee -a "$log"; exit 1
		fi
		stamp "$label: $release, dmesg clean, benching" | tee -a "$log"
		( cd "$KERNEL_DIR" && ./scripts/bench_release_iperf3.sh "$label" ) \
			> "$output/bench-$label.log" 2>&1 || { stamp "FAIL bench $label" | tee -a "$log"; exit 1; }
		results="$(cd "$KERNEL_DIR" && ls -dt test_results_release_iperf3_* | head -1)"
		mv "$KERNEL_DIR/$results" "$output/results-$label"
		rx="$(awk -F'|' '/^\| *TCP RX /{gsub(/[ *]/,"",$4); print $4}' "$output/results-$label/RESULTS.md")"
		tx="$(awk -F'|' '/^\| *\*\*TCP TX /{gsub(/[ *]/,"",$4); print $4}' "$output/results-$label/RESULTS.md")"
		printf '%s\t%s\t%s\t%s\t%s\n' "$label" "$(sha256sum "$image" | cut -c1-12)" \
			"$release" "$rx" "$tx" >> "$output/SUMMARY.tsv"
		stamp "$label: TCP RX $rx, TCP TX $tx" | tee -a "$log"
		LAST_RELEASE=$release
	}

	local n=1
	point "ref$n" "$reference"; ref_release=$LAST_RELEASE
	for c in "$@"; do
		point "$(basename "$c")" "$c/kernel.img"
		n=$((n + 1))
		point "ref$n" "$reference"
		[ "$LAST_RELEASE" = "$ref_release" ] ||
			{ stamp "FAIL reference now runs $LAST_RELEASE, not $ref_release" | tee -a "$log"; exit 1; }
	done
	stamp "DONE: $output/SUMMARY.tsv" | tee -a "$log"
}

case "${1:-}" in
	build) shift; do_build "$@" ;;
	bench) shift; do_bench "$@" ;;
	-h|--help) usage ;;
	*) usage >&2; exit 2 ;;
esac
