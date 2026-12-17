#!/bin/bash
# Decode one bounded profile generation and produce the exact TX selection.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
# The I-MEM tools (Python) come from the platform repository, rtl8196e-linux,
# the checkout build_kernel.sh builds from.
IMEM_TOOLS="${PLATFORM_SRC:?set PLATFORM_SRC to a checkout of rtl8196e-linux}/kernel/imem"
KERNEL_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
# Same rule as build_kernel.sh: a Lexra toolchain already on PATH wins,
# otherwise the one in the firmware's x-tools/.
command -v mips-lexra-linux-musl-nm >/dev/null 2>&1 ||
	export PATH="$KERNEL_DIR/../../x-tools/mips-lexra-linux-musl/bin:$PATH"
LINE="${1:-}"
CAPTURES="${2:-}"
# The exact point release of the line comes from the platform's table of lines.
VERSION="$(awk -F '\t' -v l="$LINE" '!/^#/ && $1 == l {print $2; exit}' \
	"$PLATFORM_SRC/kernel/lines.tsv")"
if [ -z "$LINE" ] || [ -z "$VERSION" ]; then
	echo "usage: $0 <line> <capture-directory>   (a line of $PLATFORM_SRC/kernel/lines.tsv)" >&2
	exit 2
fi
[ -d "$CAPTURES" ] || { echo "capture directory not found: $CAPTURES" >&2; exit 2; }
CAPTURES="$(realpath "$CAPTURES")"
REFERENCE="$KERNEL_DIR/imem-work/$VERSION/profile-reference"
BUILD="$KERNEL_DIR/linux-$LINE-imem-profile-rtl8196e"
SYMBOLS="$CAPTURES/vmlinux.symbols.txt"
# IMEM_RX_WEIGHT adds RX coverage to the TX objective (0 = TX-only);
# IMEM_MANIFEST names the output when several weights are compared.
RX_WEIGHT="${IMEM_RX_WEIGHT:-0}"
MANIFEST="${IMEM_MANIFEST:-$CAPTURES/selection-manifest.json}"

mips-lexra-linux-musl-nm -n "$REFERENCE/vmlinux" >"$SYMBOLS"
for direction in tx rx; do
	for capture in 1 2; do
		python3 "$IMEM_TOOLS/profile_decode.py" \
			--load "$CAPTURES/$direction$capture.bin" \
			--idle "$CAPTURES/idle1.bin" --idle "$CAPTURES/idle2.bin" \
			--symbols "$SYMBOLS" --duration 180 \
			--label "$direction$capture" \
			--out "$CAPTURES/$direction$capture.json"
	done
done

python3 "$IMEM_TOOLS/select_profile.py" \
	--build-dir "$BUILD" --reference "$REFERENCE" \
	--tx "$CAPTURES/tx1.json" --tx "$CAPTURES/tx2.json" \
	--rx "$CAPTURES/rx1.json" --rx "$CAPTURES/rx2.json" \
	--release "$VERSION" --replicates 200 --rx-weight "$RX_WEIGHT" \
	--out "$MANIFEST"

python3 - "$MANIFEST" <<'PY'
import json, sys
m = json.load(open(sys.argv[1]))
if not m["bootstrap"]["pass"]:
    raise SystemExit("bootstrap retention is below 80%; take exactly two more TX captures")
print(f"selection manifest: {sys.argv[1]}")
PY
