#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-only
# Generate a QEMU-only flash from static Lexra binaries, without device data.
set -euo pipefail
if [[ $# != 3 ]]; then
    echo "Usage: $0 <static-BusyBox> <static-iperf3> <new-flash.bin>" >&2
    exit 2
fi
busybox=$(realpath "$1")
iperf=$(realpath "$2")
output=$(realpath -m "$3")
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
mkdir -p "$work/rootfs"/{bin,sbin,usr/bin,dev,proc,sys,tmp}
install -m 755 "$busybox" "$work/rootfs/bin/busybox"
install -m 755 "$iperf" "$work/rootfs/usr/bin/iperf3"
for app in sh cat dmesg echo grep ip ls mkdir mount sleep sync uname killall; do
    ln -s busybox "$work/rootfs/bin/$app"
done
cat > "$work/rootfs/sbin/init" <<'INIT'
#!/bin/busybox sh
export PATH=/bin:/usr/bin
mount -t proc proc /proc
mount -t sysfs sysfs /sys
mount -t devtmpfs devtmpfs /dev 2>/dev/null
mount -t tmpfs tmpfs /tmp
ip link set lo up
ip addr add 192.168.1.1/24 dev eth0
ip link set eth0 up
sleep 2
iperf3 -s -D
sleep 1
echo "study: ready $(uname -r)"
PS1= exec sh
INIT
chmod 755 "$work/rootfs/sbin/init"
mksquashfs "$work/rootfs" "$work/rootfs.sqfs" -comp xz -all-root -noappend -processors 2 >/dev/null
python3 - "$work/rootfs.sqfs" "$output" <<'PY'
import sys
from pathlib import Path
rootfs=Path(sys.argv[1]).read_bytes()
if len(rootfs)>0x200000:
    raise SystemExit('Lidl rootfs partition overflow')
# The Lidl DTS places its 2 MiB rootfs at offset 0x200000 in 16 MiB NOR.
# Direct boot loads the kernel ELF, so the other partitions are erased.
with Path(sys.argv[2]).open('xb') as flash:
    flash.write(b'\xff'*0x200000)
    flash.write(rootfs)
    flash.write(b'\xff'*(0x1000000-0x200000-len(rootfs)))
PY
