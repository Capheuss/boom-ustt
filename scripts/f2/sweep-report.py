#!/usr/bin/env python3
"""Cycles, overhead and impede-table stall share per benchmark from a run-images.sh results directory (#64).

    scripts/f2/sweep-report.py <runs dir> [baseline name]      # e.g. logs/64-f2/runs/results/runs baseline

Cycles are mcycle over each benchmark's timed region, from its uartlog. The AutoCounter samples the stall
counter's running total every READRATE target cycles for the whole simulation: the program load (counter flat),
then the benchmark, then HTIF printing, where the core spins and µSTT images stall at a steady rate. So the stall
share is taken over the benchmark's own window: from the sample before the counter first rises, for mcycle
cycles. That window also holds the benchmark's setup before its timed region, which is small next to it.
Benchmarks shorter than a few READRATE periods get a coarse share. Exits 1 if any run failed or a count is missing.
"""
import csv
import math
import os
import re
import sys


def uart(path):
    t = open(path, errors="replace").read()
    c = re.findall(r"^mcycle = (\d+)$", t, re.M)
    i = re.findall(r"^minstret = (\d+)$", t, re.M)
    return (int(c[-1]) if c else None, int(i[-1]) if i else None, "*** PASSED ***" in t)


def stall_share(path, cycles):
    rows = []
    with open(path) as f:
        for r in csv.reader(f):
            if len(r) == 3 and r[0].isdigit():
                rows.append((int(r[1]), int(r[2])))
    start = next((k for k in range(1, len(rows)) if rows[k][1] > rows[k - 1][1]), None)
    if start is None:
        return 0.0
    t0, s0 = rows[start - 1]
    t1, s1 = next((r for r in rows if r[0] >= t0 + cycles), rows[-1])
    return (s1 - s0) / (t1 - t0)


def main():
    root = sys.argv[1]
    base = sys.argv[2] if len(sys.argv) > 2 else "baseline"
    images = sorted(d for d in os.listdir(root) if os.path.isdir(f"{root}/{d}"))
    others = [d for d in images if d != base]
    benches = sorted(b for b in os.listdir(f"{root}/{base}") if os.path.isdir(f"{root}/{base}/{b}"))
    head = ["bench", f"{base} cycles"] + [f"{o} cycles" for o in others] + [f"{o}/{base}" for o in others] \
        + [f"{o} stall" for o in others]
    print("| " + " | ".join(head) + " |")
    print("| --- |" + " ---: |" * (len(head) - 1))
    ratios = {o: [] for o in others}
    bad = 0
    for b in benches:
        res = {d: uart(f"{root}/{d}/{b}/uartlog") for d in [base] + others if os.path.exists(f"{root}/{d}/{b}/uartlog")}
        if len(res) != len(others) + 1 or not all(r[0] and r[2] for r in res.values()) \
                or len({r[1] for r in res.values()}) != 1:   # same binary, so the same instret everywhere
            print(f"| {b} | missing, failed or instret differs: {res} |")
            bad = 1
            continue
        bc = res[base][0]
        cells = [b, str(bc)] + [str(res[o][0]) for o in others]
        cells += [f"{res[o][0] / bc:.3f}" for o in others]
        for o in others:
            ac = f"{root}/{o}/{b}/AUTOCOUNTER0.csv"
            cells.append(f"{stall_share(ac, res[o][0]):.3f}" if os.path.exists(ac) else "")
            ratios[o].append(res[o][0] / bc)
        print("| " + " | ".join(cells) + " |")
    for o in others:
        if ratios[o]:
            g = math.exp(sum(map(math.log, ratios[o])) / len(ratios[o]))
            print(f"\ngeomean {o}/{base}: {g:.3f} over {len(ratios[o])} benchmarks")
    sys.exit(bad)


if __name__ == "__main__":
    main()
