#!/bin/bash
# build_docker_image.sh — build the build-environment image (Dockerfile).
#
# The Lexra toolchain recipe is the platform's: toolchain/ of rtl8196e-linux at
# the commit in ../platform.pin, located (or fetched into .platform/) by
# lib/platform.sh. It reaches the build as the named context "lexra-recipe".
#
#   ./build_docker_image.sh                 # tag rtl8196e-gateway-builder
#   IMAGE=<tag> ./build_docker_image.sh     # another tag
#   ./build_docker_image.sh --no-cache      # extra arguments go to docker build
set -e
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
. "${PROJECT_ROOT}/lib/platform.sh"
platform_resolve || exit 1
echo "Toolchain recipe: ${PLATFORM_SRC}/toolchain @ ${PLATFORM_COMMIT}"
exec docker build --build-context "lexra-recipe=${PLATFORM_SRC}/toolchain" \
    -t "${IMAGE:-rtl8196e-gateway-builder}" "$@" "$SCRIPT_DIR"
