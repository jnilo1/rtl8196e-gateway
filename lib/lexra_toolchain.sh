# lexra_toolchain.sh — check that the Lexra toolchain a build is about to use
# was built from the recipe this firmware pins. Sourced by every script that compiles for
# the RTL8196E, right after it has put the compiler on PATH; POSIX sh, since
# most of them run under /bin/sh:
#
#   . "${PROJECT_ROOT}/lib/lexra_toolchain.sh"; lexra_toolchain_check || exit 1
#
# The recipe is toolchain/ of the platform repository rtl8196e-linux, at the
# commit in platform.pin (crosstool-NG pin and config + GCC / binutils / musl
# patches); lib/platform.sh locates it, fetching it into .platform/ when
# PLATFORM_SRC is unset. build_toolchain.sh and the Docker image write
# its fingerprint (recipe_fingerprint.sh) into the installed prefix as
# .recipe-fingerprint. A compiler already on PATH keeps precedence (Docker
# images rely on it), so the check reads the prefix of the compiler that PATH
# actually selects, not the one the script would have added.
#
#   fingerprints match   → ok
#   fingerprints differ  → error: built from another recipe (patches changed
#                          with the same GCC version, for instance); rebuild it
#   no fingerprint       → warning: built before fingerprinting, recipe unknown;
#                          an error when LEXRA_TOOLCHAIN_STRICT=1 (release builds)
#
#   LEXRA_RECIPE_DIR=<d>   recipe to compare with (default: the pinned platform's)
#   LEXRA_TOOLCHAIN_QUIET=1  no message when the fingerprints match

lexra_toolchain_check() {
    local root recipe gcc prefix want have
    recipe="${LEXRA_RECIPE_DIR:-}"
    if [ -z "$recipe" ]; then
        # Callers source this file as ${PROJECT_ROOT}/lib/lexra_toolchain.sh,
        # most of them from /bin/sh: PROJECT_ROOT names the root, and
        # BASH_SOURCE (a bash-only expansion, hence the eval) is the fallback.
        root="${PROJECT_ROOT:-}"
        if [ -z "$root" ] && [ -n "${BASH_VERSION:-}" ]; then
            eval 'root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"'
        fi
        [ -n "$root" ] || { echo "ERROR: lexra_toolchain_check needs PROJECT_ROOT" >&2; return 1; }
        . "${root}/lib/platform.sh"
        platform_resolve || return 1
        recipe="${PLATFORM_SRC}/toolchain"
    fi
    gcc="$(command -v mips-lexra-linux-musl-gcc 2>/dev/null)" || {
        echo "ERROR: mips-lexra-linux-musl-gcc not found on PATH" >&2
        return 1
    }
    prefix="$(cd "$(dirname "$gcc")/.." && pwd)"
    want="$(sh "${recipe}/recipe_fingerprint.sh")" || {
        echo "ERROR: cannot fingerprint the toolchain recipe in $recipe" >&2
        return 1
    }
    have="$(cat "${prefix}/.recipe-fingerprint" 2>/dev/null || true)"
    if [ "$have" = "$want" ]; then
        [ "${LEXRA_TOOLCHAIN_QUIET:-0}" = "1" ] || echo "Toolchain recipe: ${want} (matches ${prefix})"
        return 0
    fi
    if [ -z "$have" ]; then
        echo "WARNING: the Lexra toolchain at ${prefix} has no recipe fingerprint" >&2
        echo "  (built before fingerprinting): it cannot be matched with the recipe." >&2
        echo "  Rebuild it to verify: LEXRA_REBUILD=1 1-Build-Environment/build_toolchain.sh" >&2
        if [ "${LEXRA_TOOLCHAIN_STRICT:-0}" = "1" ]; then
            echo "ERROR: LEXRA_TOOLCHAIN_STRICT=1 requires a fingerprinted toolchain" >&2
            return 1
        fi
        return 0
    fi
    echo "ERROR: the Lexra toolchain at ${prefix} was built from another recipe" >&2
    echo "  installed: ${have}" >&2
    echo "  recipe:    ${want} (${recipe})" >&2
    echo "  Rebuild it: LEXRA_REBUILD=1 1-Build-Environment/build_toolchain.sh" >&2
    return 1
}
