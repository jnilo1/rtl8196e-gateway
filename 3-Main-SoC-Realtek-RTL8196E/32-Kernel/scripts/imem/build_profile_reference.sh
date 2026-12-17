#!/bin/bash
# Build an isolated, genuinely empty-I-MEM profiling reference.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
# The I-MEM tools (Python) come from the platform repository, rtl8196e-linux,
# the checkout build_kernel.sh builds from.
IMEM_TOOLS="${PLATFORM_SRC:?set PLATFORM_SRC to a checkout of rtl8196e-linux}/kernel/imem"
KERNEL_DIR="$(cd "${SCRIPT_DIR}/../.." && pwd)"
# Same rule as build_kernel.sh: a Lexra toolchain already on PATH wins,
# otherwise the one in the firmware's x-tools/.
command -v mips-lexra-linux-musl-nm >/dev/null 2>&1 ||
    export PATH="${KERNEL_DIR}/../../x-tools/mips-lexra-linux-musl/bin:$PATH"
KERNEL_LINE="${1:-}"

# The exact point release of the line comes from the platform's table of lines.
KERNEL_VERSION="$(awk -F '\t' -v l="$KERNEL_LINE" '!/^#/ && $1 == l {print $2; exit}' \
    "${PLATFORM_SRC}/kernel/lines.tsv")"
if [ -z "$KERNEL_LINE" ] || [ -z "$KERNEL_VERSION" ]; then
    echo "usage: $0 <line>   (a line of ${PLATFORM_SRC}/kernel/lines.tsv)" >&2
    exit 2
fi

OUT_DIR="${KERNEL_DIR}/imem-work/${KERNEL_VERSION}/profile-reference"
BUILD_DIR="${KERNEL_DIR}/linux-${KERNEL_LINE}-imem-profile-rtl8196e"
IMAGE="${OUT_DIR}/kernel.img"

mkdir -p "$OUT_DIR"

build_args=(clean)
if [ "${IMEM_PROFILE_REUSE:-0}" = "1" ]; then
    build_args=()
fi

env KERNEL="$KERNEL_LINE" \
    BOARD=lidl \
    BUILD_TAG=imem-profile \
    IMEM_PROFILE=1 \
    VMLINUX_LINK_MAP=1 \
    IMAGE_OUT="$IMAGE" \
    "${KERNEL_DIR}/build_kernel.sh" "${build_args[@]}"

cp "$BUILD_DIR/vmlinux" "$OUT_DIR/vmlinux"
cp "$BUILD_DIR/System.map" "$OUT_DIR/System.map"
cp "$BUILD_DIR/.config" "$OUT_DIR/config"
cp "$BUILD_DIR/vmlinux.unstripped.map" "$OUT_DIR/link.map"

read -r iram_addr iram_tail < <(
    "${CROSS_COMPILE:-mips-lexra-linux-musl-}nm" -n "$OUT_DIR/vmlinux" |
        awk '$3 == "__iram" {a=$1} $3 == "__iram_tail" {t=$1} END {print a, t}'
)

if [ -z "$iram_addr" ] || [ -z "$iram_tail" ]; then
    echo "ERROR: the profiling reference has no complete I-MEM bounds" >&2
    exit 1
fi
if [ "$iram_addr" != "$iram_tail" ]; then
    echo "ERROR: profiling reference I-MEM is not empty: ${iram_addr}-${iram_tail}" >&2
    exit 1
fi

python3 "$IMEM_TOOLS/scan_dynamic_code.py" \
    --reference "$OUT_DIR" --config "$OUT_DIR/config" \
    --cross "${CROSS_COMPILE:-mips-lexra-linux-musl-}" --gate-window

sha256sum "$IMAGE" "$OUT_DIR/vmlinux" "$OUT_DIR/System.map" \
    "$OUT_DIR/config" "$OUT_DIR/link.map" > "$OUT_DIR/SHA256SUMS"

echo ""
echo "I-MEM profiling reference ready: $OUT_DIR"
echo "  Linux : $KERNEL_VERSION"
echo "  I-MEM : empty at 0x$iram_addr"
echo "  Image : $IMAGE"
