#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-only
"""Search ordered I-MEM policies on validated RLX1 captures of one reference."""
import argparse
import collections
import csv
import hashlib
import json
import math
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

SOURCE = Path(__file__).resolve().parent / 'replay-search'
# Order known to replay-search/engine.h
CLASSES = ('TX', 'RX', 'UDP_TX', 'UDP_RX')


def digest(path):
    with path.open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def census(platform, build, cross):
    tools = platform / 'kernel/imem'
    sys.path.insert(0, str(tools))
    import select_profile as sel
    geometry, _ = sel.object_index(cross+'readelf', sel.archive_objects(cross+'ar', str(build)), str(build))
    sites, _, _ = sel.dynamic_sites(str(tools), cross, str(build), str(build/'.config'))
    sections, _ = sel.link_map_index(str(build/'vmlinux.unstripped.map'), str(build))
    symbols = {name:int(addr,16) for addr, _, name in map(str.split,(build/'System.map').read_text().splitlines())}
    if symbols['__iram'] != symbols['__iram_tail'] or symbols['__iram'] % 16384:
        raise ValueError('reference must have an aligned empty I-MEM window')
    exclude = {line.split()[0] for line in (tools/'exclude.tsv').read_text().splitlines() if line.startswith('.')}
    sections = [row for row in sections if 0x80000000 <= row[0] < row[1] <= symbols['_etext']]
    counts = collections.Counter(row[2:] for row in sections)
    rows = []
    for start, end, obj, name in sections:
        key = obj, name
        g = geometry.get(key)
        size = end-start
        reason = ''
        if not g or g['size'] != size or (start|size)&3 or not g['align'] or g['align']&(g['align']-1):
            reason = 'invalid geometry'
        elif counts[key] != 1:
            reason = 'ambiguous section'
        elif name in exclude or 'G' in g['flags'] or size > sel.BUDGET:
            reason = 'platform exclusion, ELF group or size limit'
        elif any(start <= address < end for address, *_ in sites):
            reason = 'runtime patch'
        rows.append(dict(start=start, size=size, align=g['align'] if g else 0,
                         object=obj, section=name, reason=reason))
    return rows


def pool_file(work, pool):
    if not pool:
        raise ValueError('no eligible sections')
    (work/'pool.txt').write_text(''.join(f"{r['start']:x} {r['size']} {r['align']} 0\n" for r in pool))
    (work/'pool.json').write_text(json.dumps(pool, indent=2)+'\n')


def compile_tool(work, name, size, phases):
    command = ['g++','-std=c++17','-O3','-fopenmp',f'-DPOOL_SIZE={size}',f'-DPHASE_COUNT={phases}',str(SOURCE/(name+'.cpp')),'-o',str(work/name)]
    if name == 'split':
        command.append('-lz')
    subprocess.run(command, check=True)


def baseline_ids(path, pool):
    number = {(r['object'], r['section']): i for i, r in enumerate(pool, 1)}
    names = [tuple(line.split()) for line in path.read_text().splitlines() if line and line[0] != '#']
    missing = [name for name in names if name not in number]
    if missing or not names:
        raise ValueError(f'{path}: sections outside the pool: {missing}')
    return [number[name] for name in names]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--platform', type=Path, required=True)
    parser.add_argument('--build', type=Path, required=True, help='empty reference build with link map and objects')
    parser.add_argument('--out', type=Path, required=True, help='new search output directory')
    parser.add_argument('--kit', type=Path, required=True, help='QEMU OUT containing icache-replay')
    parser.add_argument('--cross', required=True, help='absolute cross compiler prefix')
    parser.add_argument('--tx', type=Path, action='append', required=True)
    parser.add_argument('--rx', type=Path, action='append', required=True)
    parser.add_argument('--udp-tx', type=Path, action='append', default=[])
    parser.add_argument('--udp-rx', type=Path, action='append', default=[])
    parser.add_argument('--rx-weight', type=float, default=.1)
    parser.add_argument('--udp-tx-weight', type=float, default=0., help='share of the TCP TX weight, see --baseline')
    parser.add_argument('--udp-rx-weight', type=float, default=0., help='share of the TCP TX weight, see --baseline')
    parser.add_argument('--baseline', type=Path, help='policy whose misses per MiB scale the UDP classes to TCP TX')
    parser.add_argument('--threads', type=int, default=min(8, os.cpu_count() or 1))
    args = parser.parse_args()
    udp_weights = [args.udp_tx_weight, args.udp_rx_weight]
    if any(not math.isfinite(w) or w < 0 for w in [args.rx_weight, *udp_weights]) or args.threads < 1:
        parser.error('invalid weight or thread count')
    if any(w and not paths for w, paths in zip(udp_weights, (args.udp_tx, args.udp_rx))):
        parser.error('a UDP weight needs a capture of its class')
    if any(udp_weights) and not args.baseline:
        parser.error('UDP weights need --baseline')
    platform, build, work, kit = (p.resolve() for p in (args.platform,args.build,args.out,args.kit))
    captures = [(p.resolve(), direction) for direction, paths in zip(CLASSES, (args.tx, args.rx, args.udp_tx, args.udp_rx)) for p in paths]
    if len({p for p,_ in captures}) != len(captures):
        parser.error('duplicate capture')
    work.mkdir(parents=True, mode=0o700)
    os.environ['OMP_NUM_THREADS'] = str(args.threads)
    kernel = build/'vmlinux'
    baseline = digest(kernel)
    trace_paths, metadata, volumes, baseline_misses = [], [], [], []
    settings = None
    replay = platform/'tests/qemu/icache/replay.py'
    for path, direction in captures:
        meta = json.loads((path/'capture.json').read_text())
        if meta['kernel_sha256'] != baseline or \
                ('UDP_' if meta.get('protocol') == 'UDP' else '') + meta['direction'] != direction:
            raise ValueError(f'{path}: wrong reference, protocol or direction')
        current_settings = {key: meta.get(key) for key in ('flash_sha256', 'qemu_sha256',
                            'plugin_sha256', 'seconds', 'shift')}
        if settings is None:
            settings = current_settings
        elif current_settings != settings:
            raise ValueError(f'{path}: capture settings differ from the first transfer')
        volume = meta['receiver_bytes'] / 2**20
        if not math.isfinite(volume) or volume <= 0:
            raise ValueError(f'{path}: invalid receiver volume')
        result = json.loads(subprocess.check_output([sys.executable,str(replay),str(path),'--out',str(kit),'--kernel',str(kernel),'--nm',args.cross+'nm'],text=True))
        baseline_misses.append(result['reference']['k_miss'])
        volumes.append(f'{volume:.17g} {CLASSES.index(direction)}')
        trace = [path/f'fetch.{i}.gz' for i in range(2)]
        trace_paths.extend(str(p) for p in trace)
        metadata.append(dict(directory=str(path), direction=direction, receiver_bytes=meta['receiver_bytes'],
                             capture_sha256=digest(path/'capture.json'),
                             sha256={p.name: digest(p) for p in trace}))
    (work/'inputs.json').write_text(json.dumps(dict(reference_sha256=baseline, reference=str(build), platform=str(platform), revision=subprocess.check_output(['git','-C',str(platform),'rev-parse','HEAD'],text=True).strip(), rx_weight=args.rx_weight, udp_tx_weight=args.udp_tx_weight, udp_rx_weight=args.udp_rx_weight, baseline=args.baseline and args.baseline.read_text(), capture_settings=settings, captures=metadata),indent=2)+'\n')
    rows = census(platform, build, args.cross)
    eligible = [r for r in rows if not r['reason']]
    phases = len(captures)
    pool_file(work, eligible)
    compile_tool(work,'split',len(eligible),phases)
    observed = set(map(int,subprocess.check_output([str(work/'split'),'census',*trace_paths],cwd=work,text=True).split()))
    sys.path.insert(0,str(platform/'kernel/imem'))
    from apply_local_holes import move_section
    pool = []
    with tempfile.TemporaryDirectory(dir=work) as tmp:
        for number, row in enumerate(eligible,1):
            if number not in observed:
                row['reason']='not observed'
                continue
            obj=Path(tmp)/'copy.o'
            shutil.copyfile(build/row['object'],obj)
            try:
                _,_,_,size,align=move_section(obj,row['section'],'.iram.sel.0000')
                if (size,align)!=(row['size'],row['align']):
                    raise ValueError('mover geometry mismatch')
            except (SystemExit,ValueError) as error:
                row['reason']=f'mover: {error}'
                continue
            pool.append(row)
    with (work/'census.csv').open('w') as stream:
        writer = csv.DictWriter(stream, fieldnames=rows[0].keys())
        writer.writeheader()
        writer.writerows(rows)
    pool_file(work,pool)
    def write_weights(*weights):
        (work/'vol.txt').write_text(' '.join(f'{w:.17g}' for w in weights)+'\n'+'\n'.join(volumes)+'\n')
    write_weights(1, args.rx_weight, 0, 0)
    print(f'{len(pool)} observed, movable sections across {phases} transfers',flush=True)
    for name in ('split','greedy','local','verify'):
        compile_tool(work,name,len(pool),phases)
    subprocess.run([str(work/'split'),'split',*trace_paths],cwd=work,check=True)
    (work/'step0.ids').write_text('\n')
    def verify(*names):
        return subprocess.check_output([str(work/'verify'),*names],cwd=work,text=True)
    empty = list(map(int,verify('step0.ids').strip().split(',')[1:]))
    if empty != baseline_misses:
        raise ValueError(f'per-set replay mismatch: {empty} != {baseline_misses}')
    if any(udp_weights):
        # Misses per MiB differ between classes: scale UDP so that a weight reads as a share of TCP TX.
        (work/'baseline.ids').write_text(' '.join(map(str, baseline_ids(args.baseline, pool)))+'\n')
        misses = map(int, verify('baseline.ids').strip().split(',')[1:])
        per_mib = {name: [] for name in CLASSES}
        for count, line in zip(misses, volumes):
            volume, index = line.split()
            per_mib[CLASSES[int(index)]].append(count/float(volume))
        mean = {name: sum(v)/len(v) for name, v in per_mib.items() if v}
        write_weights(1, args.rx_weight, *(w and w*mean['TX']/mean[name] for w, name in zip(udp_weights, CLASSES[2:])))
    subprocess.run([str(work/'greedy')],cwd=work,check=True)
    subprocess.run([str(work/'local')],cwd=work,check=True)
    # Compare independently computed full sequential replay with the optimized search.
    validation = verify('step0.ids','greedy.ids','candidate.ids')
    (work/'validation.csv').write_text(validation)
    for filename, line in zip(('greedy.csv','local.csv'),validation.splitlines()[1:]):
        with (work/filename).open() as stream:
            predicted = list(csv.DictReader(stream))[-1]
        if list(map(int,line.split(',')[1:])) != [int(predicted[f'misses{i}']) for i in range(phases)]:
            raise ValueError(f'{filename}: optimized/full replay mismatch')
    ids=list(map(int,(work/'candidate.ids').read_text().split()))
    selected=[pool[i-1] for i in ids]
    ranges=''.join(f"{r['start']} {r['size']}\n" for r in selected)
    for index,(path,_) in enumerate(captures):
        raw=subprocess.check_output([str(kit/'icache-replay'),str(path/'fetch.0.gz'),str(path/'fetch.1.gz')],input=ranges,text=True)
        oracle=int(raw.splitlines()[3].split()[1])
        if oracle != int(predicted[f'misses{index}']):
            raise ValueError(f'{path}: platform oracle mismatch')
    with (work/'candidate.tsv').open('w') as stream:
        stream.write(f'# RTL8196E production I-MEM policy v1\n# Experimental fixed-trace selection, weights RX {args.rx_weight}, UDP TX {args.udp_tx_weight}, UDP RX {args.udp_rx_weight}. Hardware confirmation pending.\n')
        for row in selected:
            stream.write(f"{row['object']}\t{row['section']}\n")
    print(f"Candidate: {len(selected)} sections, {predicted['bytes']} bytes; misses/MiB " +
          ', '.join(f'{name} {predicted[name]}' for name in CLASSES))


if __name__ == '__main__':
    main()
