#!/bin/sh
# build_ncursesw.sh — Build STATIC ncursesw with Lexra toolchain (musl 1.2.5) for RTL8196E
#
# ncurses: Terminal handling library (wide character version)
# Source: https://ftp.gnu.org/gnu/ncurses/
# License: MIT
#
# J. Nilo - Dec 2025

set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
# Project root is 4 levels up: nano -> 34-Userdata -> 3-Main-SoC -> project root
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/../../.." && pwd)"

# Configuration
VERSION="6.6"
# SHA-256 of ncurses-6.6.tar.gz, whose GNU signature (ncurses-6.6.tar.gz.sig,
# Thomas E. Dickey's key in the GNU keyring) was checked when it was pinned.
SOURCE_SHA256="355b4cbbed880b0381a04c46617b7656e362585d52e9cf84a67e2009b749ff11"
SOURCE_DIR="${SCRIPT_DIR}/ncurses-${VERSION}"
INSTALL_PREFIX="${SCRIPT_DIR}/ncursesw-install"

# Download if necessary (into script directory), checked before extraction
if [ ! -d "$SOURCE_DIR" ]; then
    echo "Downloading ncurses-${VERSION}..."
    . "${PROJECT_ROOT}/lib/fetch_source.sh"
    fetch_source "https://ftp.gnu.org/gnu/ncurses/ncurses-${VERSION}.tar.gz" \
        "${SOURCE_SHA256}" "${SCRIPT_DIR}"
fi

# Toolchain
TOOLCHAIN_DIR="${PROJECT_ROOT}/x-tools/mips-lexra-linux-musl"
if ! command -v mips-lexra-linux-musl-gcc >/dev/null 2>&1; then
    export PATH="${TOOLCHAIN_DIR}/bin:$PATH"
fi
. "${PROJECT_ROOT}/lib/lexra_toolchain.sh"; lexra_toolchain_check || exit 1
export CROSS_COMPILE="mips-lexra-linux-musl-"
export CC="${CROSS_COMPILE}gcc"
export AR="${CROSS_COMPILE}ar"
export RANLIB="${CROSS_COMPILE}ranlib"
export STRIP="${CROSS_COMPILE}strip"
export CFLAGS="-Os -fno-stack-protector"

# Build
cd "$SOURCE_DIR"
[ -f Makefile ] && make clean || true

./configure \
  --host=mips-lexra-linux-musl \
  --prefix="$INSTALL_PREFIX" \
  --without-cxx \
  --without-cxx-binding \
  --without-ada \
  --without-manpages \
  --without-progs \
  --without-tests \
  --without-debug \
  --without-profile \
  --without-shared \
  --with-normal \
  --enable-widec \
  --disable-database \
  --with-fallbacks=vt100,vt102,xterm,xterm-256color,linux \
  --disable-db-install \
  --without-dlsym

make
make install

echo "✅ ncursesw installed in $INSTALL_PREFIX"
