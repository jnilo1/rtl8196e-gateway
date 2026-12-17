# fetch_source.sh — download a source tarball, check it, extract it.
# POSIX sh; sourced by the userdata build scripts (most run under /bin/sh).
#
#   . "${PROJECT_ROOT}/lib/fetch_source.sh"
#   fetch_source <url> <sha256> <dest dir>
#
# The tarball is downloaded into a temporary file and extracted into
# <dest dir> only if its SHA-256 is <sha256>; nothing is left behind on
# failure. Each script pins the SHA-256 of its default version, checked when
# the pin was set against a source independent of the download (upstream
# signature or digest, Alpine's APKBUILD); another version needs its own
# digest, passed by the caller (the scripts take SOURCE_SHA256).

fetch_source() {
    _fs_url="$1"
    _fs_want="$2"
    _fs_dest="$3"
    if [ -z "$_fs_want" ]; then
        echo "ERROR: no SHA-256 given for ${_fs_url}" >&2
        return 1
    fi
    _fs_tmp="$(mktemp -d)" || return 1
    _fs_file="${_fs_tmp}/${_fs_url##*/}"
    if ! wget -q -O "$_fs_file" "$_fs_url"; then
        echo "ERROR: cannot download ${_fs_url}" >&2
        rm -rf "$_fs_tmp"
        return 1
    fi
    _fs_have="$(sha256sum "$_fs_file" | cut -d' ' -f1)"
    if [ "$_fs_have" != "$_fs_want" ]; then
        echo "ERROR: ${_fs_url##*/} does not have the expected SHA-256" >&2
        echo "  expected ${_fs_want}" >&2
        echo "  got      ${_fs_have}" >&2
        echo "  (another version than the default needs SOURCE_SHA256=<its digest>)" >&2
        rm -rf "$_fs_tmp"
        return 1
    fi
    echo "    sha256 OK (${_fs_have})"
    if ! tar xf "$_fs_file" -C "$_fs_dest"; then
        echo "ERROR: cannot extract ${_fs_url##*/}" >&2
        rm -rf "$_fs_tmp"
        return 1
    fi
    rm -rf "$_fs_tmp"
}
