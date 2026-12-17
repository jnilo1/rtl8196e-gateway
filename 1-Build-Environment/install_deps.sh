#!/bin/bash
# install_deps.sh — Install complete build environment
#
# This script installs everything needed to build both Main SoC and Zigbee firmware:
#   1. Installs all required Ubuntu packages
#   2. Builds crosstool-ng and Lexra MIPS toolchain
#   3. Builds Realtek tools (cvimg, lzma)
#   4. Installs Silabs tools (slc-cli, Gecko SDK, ARM GCC, Commander)
#
# After running this script, both build environments are ready.
#
# Tested on: Ubuntu 22.04 LTS, WSL2
#
# J. Nilo - December 2025

set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

echo "========================================="
echo "  INSTALL BUILD DEPENDENCIES"
echo "========================================="
echo ""
echo "Project root: ${PROJECT_ROOT}"
echo ""

# Check if running as root or with sudo
if [ "$EUID" -ne 0 ]; then
    echo "This script must be run with sudo:"
    echo "   sudo ./install_deps.sh"
    exit 1
fi

# Get the real user (not root)
REAL_USER="${SUDO_USER:-$USER}"
REAL_HOME=$(getent passwd "$REAL_USER" | cut -d: -f6)

echo "Installing for user: ${REAL_USER}"
echo ""

echo "Adding i386 architecture (for some legacy tools)..."
dpkg --add-architecture i386
apt-get update -qq

echo ""
echo "Installing packages..."
echo ""

apt-get install -y \
    build-essential \
    bison \
    flex \
    gawk \
    help2man \
    texinfo \
    libtool-bin \
    autoconf \
    automake \
    libncurses5-dev \
    unzip \
    wget \
    curl \
    bzip2 \
    lbzip2 \
    xz-utils \
    zlib1g-dev \
    libc6-i386 \
    zlib1g:i386 \
    git \
    git-lfs \
    bc \
    libssl-dev \
    libelf-dev \
    cpio \
    python3 \
    python3-pip \
    python3-venv \
    squashfs-tools \
    mtd-utils \
    fakeroot \
    tftp-hpa \
    device-tree-compiler \
    rsync \
    pkg-config \
    openjdk-21-jre-headless \
    libgl1 \
    cmake \
    sshpass \
    iproute2

echo ""
echo "========================================="
echo "  BUILDING CROSSTOOL-NG"
echo "========================================="
echo ""

# The Lexra toolchain recipe is the platform's: toolchain/ of rtl8196e-linux
# at the commit in platform.pin (lib/platform.sh), fetched into .platform/
# when PLATFORM_SRC is unset. Located as the real user, so the checkout belongs to that user.
LEXRA_RECIPE="$(sudo -u "$REAL_USER" env PLATFORM_SRC="${PLATFORM_SRC:-}" \
    PLATFORM_URL="${PLATFORM_URL:-}" PLATFORM_UNPINNED="${PLATFORM_UNPINNED:-}" \
    bash -c '. "$1/lib/platform.sh" && platform_resolve && echo "${PLATFORM_SRC}/toolchain"' _ "$PROJECT_ROOT")" || {
    echo "ERROR: cannot locate the Lexra toolchain recipe (rtl8196e-linux)" >&2
    exit 1
}
echo "Toolchain recipe: ${LEXRA_RECIPE}"

# The crosstool-NG release is pinned by the toolchain recipe; the recipe's
# install_crosstool_ng.sh downloads it, checks it against crosstool-ng.sha256
# and installs it, as the real user, into x-tools/crosstool-ng-<version>/ of
# this repository, where build_toolchain.sh finds it.
sudo -u "$REAL_USER" PROJECT_ROOT="${PROJECT_ROOT}" \
    "${LEXRA_RECIPE}/install_crosstool_ng.sh"
echo ""

echo "========================================="
echo "  ALL DEPENDENCIES INSTALLED"
echo "========================================="
echo ""
echo "Packages installed:"
echo "  - Build essentials: build-essential, bison, flex, gawk, bc"
echo "  - Crosstool-ng: help2man, texinfo, libtool-bin, autoconf, automake, libncurses5-dev"
echo "  - Kernel build: libssl-dev, libelf-dev, device-tree-compiler"
echo "  - Compression: bzip2, lbzip2, xz-utils, zlib1g-dev"
echo "  - Filesystem: squashfs-tools, mtd-utils, fakeroot, cpio"
echo "  - 32-bit support: libc6-i386, zlib1g:i386"
echo "  - Flashing: tftp-hpa, sshpass, iproute2"
echo "  - Silabs tools: openjdk-21-jre-headless, libgl1"
echo "  - cpcd build: cmake"
echo "  - Other: git, git-lfs, wget, curl, unzip, python3, rsync"
echo ""

echo "========================================="
echo "  BUILDING LEXRA TOOLCHAIN"
echo "========================================="
echo ""

# Run the recipe's build_toolchain.sh as the real user, installing into this
# repository's x-tools/ (PROJECT_ROOT)
sudo -u "$REAL_USER" PROJECT_ROOT="${PROJECT_ROOT}" \
    "${LEXRA_RECIPE}/build_toolchain.sh"

echo ""
echo "========================================="
echo "  BUILDING REALTEK TOOLS"
echo "========================================="
echo ""

# Build realtek-tools (cvimg, lzma)
cd "${SCRIPT_DIR}/11-realtek-tools"
sudo -u "$REAL_USER" \
    PATH="${PROJECT_ROOT}/x-tools/mips-lexra-linux-musl/bin:$PATH" \
    PROJECT_ROOT="${PROJECT_ROOT}" \
    ./build_tools.sh

echo ""
echo "========================================="
echo "  INSTALLING SILABS TOOLS"
echo "========================================="
echo ""

# Install Silabs tools (slc-cli, Gecko SDK, ARM GCC, Commander)
cd "${SCRIPT_DIR}/12-silabs-toolchain"
sudo -u "$REAL_USER" ./install_silabs.sh

echo ""
echo "========================================="
echo "  SETUP COMPLETE"
echo "========================================="
echo ""
echo "All tools are ready. You can now build:"
echo ""
echo "  Main SoC (RTL8196E):"
echo "    cd ${PROJECT_ROOT}/3-Main-SoC-Realtek-RTL8196E"
echo "    ./build_rtl8196e.sh"
echo ""
echo "  Zigbee firmware (EFR32):"
echo "    cd ${PROJECT_ROOT}/2-Zigbee-Radio-Silabs-EFR32/24-NCP-UART-HW"
echo "    ./build_ncp.sh"
echo ""
