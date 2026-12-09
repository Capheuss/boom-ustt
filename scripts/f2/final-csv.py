#!/usr/bin/env python3
# [boom-ustt] #64: cycles and IPC per Mega config on F2, normalized to the F2 baseline, as one CSV.
#
#   final-csv.py OUT.csv LABEL=RUNS [LABEL=RUNS...]   e.g. runs-final.tgz=/tmp/final/runs
#
# Each RUNS is a run-images.sh `runs/` directory (unpacked from runs-final.tgz or runs-extra.tgz): bare-metal
# runs in runs/<config>/<bench>/uartlog (mcycle/minstret), Linux runs in runs/<config>/<tag>/uartlog (HPM lines
# from hpmrun, perf events around each SPEC benchmark). A benchmark found in several directories (a rerun) takes
# the run that finished (HPM status=0, OUT line present). SPEC rows also carry the output md5 and whether it
# matches the baseline's.
import csv, re, sys
from pathlib import Path

CONFIGS = [  # name, Chipyard config, AGFI, RTL commit of the image's build inputs
    ('baseline', 'MegaBoomV3NoPrefetchConfig', 'agfi-0f77f3f52d2c12d19', 'ce23add6'),
    ('conservative', 'MegaBoomV3NoPrefetchConservativeConfig', 'agfi-01191b34c933aba7a', 'ce23add6'),
    ('stt', 'MegaBoomV3NoPrefetchSTTConfig', 'agfi-06c64a8c12945955b', 'ce23add6'),
    ('agematrix', 'MegaBoomV3NoPrefetchSTTAgeMatrixConfig', 'agfi-0743800ea08877847', 'ce23add6'),
    ('ustt4', 'MegaBoomV3NoPrefetchUSTT4Config', 'agfi-02fae6d8699f7f556', 'ce5365cc'),
]
BARE = ['coremark100', 'coremark3', 'dhrystone', 'median', 'memcpy', 'multiply', 'qsort', 'rsort', 'spmv',
        'towers', 'vvadd']
LINUX_TAGS = ['spec9', 'spec9-xz', 'x264']

out = Path(sys.argv[1])
dirs = [(a.split('=', 1)[0], Path(a.split('=', 1)[1])) for a in sys.argv[2:]]
rows = {}  # (suite, bench, config) -> dict

def last(pat, s):
    m = re.findall(pat, s, re.M)
    return int(m[-1]) if m else None

for label, d in dirs:
    for name, *_ in CONFIGS:
        for b in BARE:
            f = d / name / b / 'uartlog'
            if not f.exists(): continue
            s = f.read_text(errors='replace')
            c, i = last(r'^mcycle = (\d+)$', s), last(r'^minstret = (\d+)$', s)
            if c: rows[('bare-metal', b, name)] = dict(cycles=c, instret=i, md5='', run=f'{label}:{name}/{b}')
        for tag in LINUX_TAGS:
            f = d / name / tag / 'uartlog'
            if not f.exists(): continue
            s = f.read_text(errors='replace')
            md5 = dict(re.findall(r'^OUT name=(\S+) md5=(\S+)', s, re.M))
            for m in re.finditer(r'^HPM name=(\S+) cycles=(\d+) instret=(\d+) .* status=(\d+)', s, re.M):
                if m[4] != '0' or m[1] not in md5: continue
                rows[('spec-cpu2017-intrate-test', m[1], name)] = dict(
                    cycles=int(m[2]), instret=int(m[3]), md5=md5[m[1]], run=f'{label}:{name}/{tag}')

with out.open('w', newline='') as fh:
    w = csv.writer(fh)
    w.writerow(['suite', 'benchmark', 'config', 'chipyard_config', 'agfi', 'rtl_commit', 'cycles', 'instret',
                'ipc', 'cycles_vs_baseline', 'output_md5', 'output_matches_baseline', 'run'])
    for suite, bench in sorted({(k[0], k[1]) for k in rows}):
        base = rows.get((suite, bench, 'baseline'))
        for name, cy, agfi, commit in CONFIGS:
            r = rows.get((suite, bench, name))
            if r is None: continue
            ipc = f"{r['instret'] / r['cycles']:.4f}" if r['instret'] else ''
            norm = f"{r['cycles'] / base['cycles']:.4f}" if base else ''
            same = '' if not r['md5'] else ('yes' if base and r['md5'] == base['md5'] else 'no')
            w.writerow([suite, bench, name, cy, agfi, commit, r['cycles'], r['instret'] or '', ipc, norm,
                        r['md5'], same, r['run']])
print(f'{out}: {sum(1 for _ in out.open()) - 1} rows')
