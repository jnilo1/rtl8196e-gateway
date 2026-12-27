#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-only
"""Capture one isolated TCP or UDP transfer with the platform RLX1 plugin."""
import argparse
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import sys
import threading


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    for name in ('platform','kit','kernel','qemu','flash','out'):
        parser.add_argument('--'+name, type=Path, required=True)
    parser.add_argument('--nm', required=True)
    parser.add_argument('--direction', choices=['TX','RX'], required=True)
    parser.add_argument('--udp', action='store_true',
                        help='UDP instead of TCP: unlimited rate for TX, 100 Mbit/s offered for RX')
    parser.add_argument('--seconds', type=int, default=20)
    parser.add_argument('--shift', type=int, default=4)
    parser.add_argument('--functional-only', action='store_true',
                        help='boot a linked candidate and exercise TCP without recording a trace')
    args=parser.parse_args()
    if args.seconds < 1 or args.shift < 0:
        parser.error('invalid duration or icount shift')
    for name in ('platform','kit','kernel','qemu','flash','out'):
        setattr(args,name,getattr(args,name).resolve())
    # The caller runs this inside a dedicated network namespace, never on a LAN.
    links=json.loads(subprocess.check_output(['ip','-j','link'],text=True))
    if {entry['ifname'] for entry in links}!={'lo','tap0'}:
        parser.error('expected an isolated namespace with lo and tap0 only')
    sys.path.insert(0,str(args.platform/'tests/qemu/icache'))
    from capture import symbols,counters,Guest
    sym=symbols(args.kernel,args.nm)
    if not args.functional_only and sym['__iram'] != sym['__iram_tail']:
        parser.error('expected zero I-MEM occupancy')
    if any(',' in str(p) for p in (args.out, args.kit, args.flash)):
        parser.error('plugin paths cannot contain commas')
    args.out.mkdir(parents=True,mode=0o700)
    # The production kernel has CONFIG_BLK_DEV_INITRD disabled. Boot it with
    # a disposable copy of the study flash containing a static TCP peer.
    flash=args.out/'flash.bin'
    shutil.copyfile(args.flash,flash)
    stats=args.out/'counts'
    plugin=f"{args.kit/'icache.so'},out={stats},trigger={sym['version_proc_show']:#x},imem_lo={sym['__iram']:#x},imem_hi={sym['__iram_tail']:#x},trace={args.out/'fetch'}"

    class FlashGuest(Guest):
        def __init__(self):
            self.dir=args.out/'guest'
            self.dir.mkdir()
            self.log=(self.dir/'console.log').open('wb')
            self.buf=b''
            self.lock=threading.Condition()
            self.n=0
            cmd=[str(args.qemu),'-M',f'rtl8196e,flash={flash},jedec=0xc84018,lanport=4',
                 '-m','32','-display','none','-monitor','none','-serial','stdio',
                 '-kernel',str(args.kernel),'-nic','tap,id=lan,ifname=tap0,script=no,downscript=no,vhost=off',
                 '-icount',f'shift={args.shift},sleep=on,align=on']
            if not args.functional_only:
                cmd += ['-plugin', plugin]
            (self.dir/'cmd.json').write_text(json.dumps(cmd,indent=2)+'\n')
            self.proc=subprocess.Popen(cmd,stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.STDOUT)
            threading.Thread(target=self._reader,daemon=True).start()
            try:
                self.expect(rb'study: ready',120)
            except BaseException:
                self.stop()
                raise

    vm=FlashGuest()
    def sh(cmd):
        status,output=vm.sh(cmd)
        if status:
            raise RuntimeError(f'{cmd}: {status}: {output}')
    try:
        sh('cat /proc/version >/dev/null')
        command=['iperf3','-c','192.168.1.1','-J','-t',str(args.seconds),'--repeating-payload']
        if args.udp:
            command += ['-u', '-b', '0' if args.direction == 'TX' else '100M']
        if args.direction == 'TX':
            command.append('-R')
        result=subprocess.run(command,capture_output=True,text=True,timeout=args.seconds+90,check=True)
        (args.out/'iperf.json').write_text(result.stdout)
        sh('cat /proc/version >/dev/null')
    finally:
        vm.stop()
        flash.unlink(missing_ok=True)
    volumes=json.loads(result.stdout)['end']['sum_received']
    if volumes['bytes'] <= 0:
        raise ValueError('empty transfer')
    meta = dict(
        kernel_sha256=hashlib.sha256(args.kernel.read_bytes()).hexdigest(),
        flash_sha256=hashlib.sha256(args.flash.read_bytes()).hexdigest(),
        qemu_sha256=hashlib.sha256(args.qemu.read_bytes()).hexdigest(),
        plugin_sha256=hashlib.sha256((args.kit/'icache.so').read_bytes()).hexdigest(),
        symbols=sym, intervals=[] if args.functional_only else counters(stats),
        direction=args.direction, protocol='UDP' if args.udp else 'TCP',
        receiver_bytes=volumes['bytes'],
        seconds=args.seconds, shift=args.shift, command=command,
    )
    (args.out/'capture.json').write_text(json.dumps(meta,indent=2)+'\n')
    print(f"{meta['protocol']} {args.direction}: {volumes['bytes']} receiver bytes")


if __name__ == '__main__':
    main()
