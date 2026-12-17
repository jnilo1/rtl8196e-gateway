# platform.sh — locate the rtl8196e-linux checkout this firmware builds from.
#
#   . "${PROJECT_ROOT}/lib/platform.sh"; platform_resolve || exit 1
#
# On success PLATFORM_SRC is the absolute path of the checkout and
# PLATFORM_COMMIT its HEAD. The platform carries the kernel port and the Lexra
# toolchain recipe (toolchain/); ../platform.pin names the commit to use.
#
#   PLATFORM_SRC=<dir>   a checkout of one's own. Refused unless its HEAD is
#                        the pinned commit and it has no uncommitted change.
#   PLATFORM_UNPINNED=1  accept such a checkout anyway (development only).
#   (unset)              the pinned commit, fetched into .platform/rtl8196e-linux
#                        at the root of this repository and reused while its
#                        HEAD is the pin.
#   PLATFORM_URL=<url>   where to fetch it from instead of platform.pin's url=
#                        (a mirror, or a local clone).
#
# Messages go to stderr. The function returns non-zero instead of exiting, so a
# script decides what a missing platform means for it. POSIX sh: the root is
# PROJECT_ROOT (callers source this file from it), or under bash the file's own
# location.

platform_resolve() {
    local root pin_file pin url dirty
    root="${PROJECT_ROOT:-}"
    if [ -z "$root" ] && [ -n "${BASH_VERSION:-}" ]; then
        eval 'root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"'
    fi
    [ -n "$root" ] || { echo "ERROR: platform_resolve needs PROJECT_ROOT" >&2; return 1; }
    pin_file="${root}/platform.pin"
    pin="$(awk -F '=' '!/^#/ && $1 == "commit" {print $2; exit}' "$pin_file" 2>/dev/null)"
    if [ -z "$pin" ]; then
        echo "ERROR: no commit= line in $pin_file" >&2
        return 1
    fi

    if [ -z "${PLATFORM_SRC:-}" ]; then
        PLATFORM_SRC="${root}/.platform/rtl8196e-linux"
        if [ "$(git -C "$PLATFORM_SRC" rev-parse HEAD 2>/dev/null)" != "$pin" ]; then
            command -v git >/dev/null 2>&1 || {
                echo "ERROR: git is needed to fetch rtl8196e-linux (or set PLATFORM_SRC)" >&2; return 1; }
            url="${PLATFORM_URL:-$(awk -F '=' '!/^#/ && $1 == "url" {print $2; exit}' "$pin_file")}"
            if [ -z "$url" ]; then
                echo "ERROR: $pin_file has no url=." >&2
                echo "  Set PLATFORM_SRC to a checkout at $pin, or PLATFORM_URL to fetch from." >&2
                return 1
            fi
            echo "Fetching rtl8196e-linux ${pin} from ${url}..." >&2
            rm -rf "$PLATFORM_SRC"
            mkdir -p "$PLATFORM_SRC"
            git -C "$PLATFORM_SRC" init -q
            # The commit fetched by its id, shallow; servers that refuse a bare
            # id (older or plain-file transports) get a full fetch instead.
            if ! git -C "$PLATFORM_SRC" fetch -q --depth 1 "$url" "$pin" 2>/dev/null; then
                git -C "$PLATFORM_SRC" fetch -q "$url" '+refs/heads/*:refs/remotes/origin/*' '+refs/tags/*:refs/tags/*' || {
                    echo "ERROR: cannot fetch rtl8196e-linux from $url" >&2; return 1; }
            fi
            git -C "$PLATFORM_SRC" -c advice.detachedHead=false checkout -q --detach "$pin" || {
                echo "ERROR: $url has no commit $pin" >&2; return 1; }
        fi
    fi

    PLATFORM_SRC="$(cd "$PLATFORM_SRC" 2>/dev/null && pwd)" || {
        echo "ERROR: PLATFORM_SRC is not a directory" >&2; return 1; }
    [ -f "${PLATFORM_SRC}/kernel/lines.tsv" ] && [ -d "${PLATFORM_SRC}/toolchain" ] || {
        echo "ERROR: not an rtl8196e-linux checkout: $PLATFORM_SRC" >&2; return 1; }

    PLATFORM_COMMIT="$(git -C "$PLATFORM_SRC" rev-parse HEAD 2>/dev/null || echo unknown)"
    dirty="$(git -C "$PLATFORM_SRC" status --porcelain --untracked-files=no 2>/dev/null | head -1)"
    if [ "$PLATFORM_COMMIT" != "$pin" ] || [ -n "$dirty" ]; then
        echo "Platform source $PLATFORM_SRC is at ${PLATFORM_COMMIT}${dirty:+ (with uncommitted changes)}," >&2
        echo "  but $pin_file pins $pin." >&2
        if [ "${PLATFORM_UNPINNED:-0}" != "1" ]; then
            echo "ERROR: refusing an unpinned platform source (PLATFORM_UNPINNED=1 for development)" >&2
            return 1
        fi
        echo "WARNING: PLATFORM_UNPINNED=1 — what is built does not come from the pinned revision" >&2
    fi
    export PLATFORM_SRC PLATFORM_COMMIT
}
