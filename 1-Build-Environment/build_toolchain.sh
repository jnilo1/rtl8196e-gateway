#!/bin/bash
# build_toolchain.sh — build the Lexra toolchain this firmware uses, into
# x-tools/mips-lexra-linux-musl at the root of this repository.
#
# The recipe is the platform's: toolchain/ of rtl8196e-linux at the commit in
# ../platform.pin (fetched into .platform/ when PLATFORM_SRC is unset; see
# lib/platform.sh). This script locates it, installs the crosstool-NG release
# it pins into x-tools/crosstool-ng-<version> (install_crosstool_ng.sh, a no-op
# once installed), then runs its build_toolchain.sh with this repository as
# the install root; every argument and variable that script documents
# (LEXRA_REBUILD=1, …) passes through. Host packages: install_deps.sh.
set -e
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
. "${PROJECT_ROOT}/lib/platform.sh"
platform_resolve || exit 1
echo "Toolchain recipe: ${PLATFORM_SRC}/toolchain @ ${PLATFORM_COMMIT}"
PROJECT_ROOT="$PROJECT_ROOT" "${PLATFORM_SRC}/toolchain/install_crosstool_ng.sh"
PROJECT_ROOT="$PROJECT_ROOT" exec "${PLATFORM_SRC}/toolchain/build_toolchain.sh" "$@"
