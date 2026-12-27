#!/usr/bin/env python3
"""Does changing several places at once make a one-shot verdict usable?

    python3 -I bench/verdict/comparison/several.py --check        # synthetic
    python3 -I bench/verdict/comparison/several.py PANELDIR K     # K places

PROTOCOL, committed before any result on real data.

The panels, windows, estimate and uncertainty are those of measure.py. The only
difference is that K units are treated together and only the rest of the panel
serves as comparisons.

Groups: 20 per panel, drawn at random with a fixed seed. No group is dropped or
redrawn for looking unusual.

Estimate: each treated unit's error under the `weighted` method of measure.py,
which FEASIBILITY.md named as the one to prefer, averaged over the group with
equal weights. The other methods are readouts.

Uncertainty: s = root mean square of that group average at the 8 earlier blocks.
Because it is measured on the average, noise the places share stays in it. The
range is e -/+ 2.306 s and an effect m is answerable when 3.148 s <= log(1 + m).

A block counts when at least 80% of the group has an error there: 21 usable days
in a past block, 26 in the window judged, and 90% of the 454 history days. A
window without 8 such past blocks is not answerable and stays in the denominator.

Go rule, the same as before: with K = 5 and the `weighted` method, at least 25%
of windows answerable at m = 0.10 and at least 90% coverage among them, in at
least two of cta, nyc_bikes and bdg2. K = 3 and K = 8 are readouts only.

These panels have been examined before, for single places, so a pass here is a
reason to design a test on new data, not evidence that the method works. Groups
overlap (20 units hold only 4 separate groups of 5), so the windows are far from
independent. Intervals resample start dates only and are too narrow.
"""

import math
import sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))
from measure import (BLOCK, BLOCKS, HISTORY, METHODS, PANELS, T, errors_at,  # noqa: E402
                     load, measures, percent, row, synthetic)

GROUPS = 20
HEAD = ("| panel | method | answerable 10% | coverage | wrong | answerable 20% | coverage | "
        "wrong | coverage, all | median s % | rmse % |\n|" + "---|" * 11)


def group_windows(y, group):
    """{method: (e, s, single)} per start day; `single` is the units' own rms s."""
    length = y.shape[1]
    rest = y[[u for u in range(len(y)) if u not in group]]
    starts = list(range(HISTORY, length - BLOCK + 1, BLOCK))
    grid = list(range(HISTORY - BLOCKS * BLOCK, starts[-1] + 1, BLOCK))
    at = {o: [errors_at(y[u], rest, o) for u in group] for o in grid}
    need = math.ceil(0.8 * len(group))
    out = {m: np.full((3, len(starts)), np.nan) for m in METHODS}
    for j, o in enumerate(starts):
        whole = [np.mean(~np.isnan(y[u, o - HISTORY:o])) >= 0.9 for u in group]
        for m in METHODS:
            def block(start, days):
                return [at[start][i][m][0] for i in range(len(group))
                        if whole[i] and m in at[start][i] and at[start][i][m][1] >= days]

            past = [block(o - b * BLOCK, 21) for b in range(1, BLOCKS + 1)]
            if any(len(errors) < need for errors in past):
                continue
            out[m][1, j] = np.sqrt(np.mean([np.mean(errors) ** 2 for errors in past]))
            out[m][2, j] = np.sqrt(np.mean([error**2 for errors in past for error in errors]))
            now = block(o, 26)
            if len(now) >= need:
                out[m][0, j] = np.mean(now)
    return out


def study(y, k, panel):
    rng = np.random.default_rng([panel, k])
    groups = [sorted(rng.choice(len(y), k, replace=False).tolist()) for _ in range(GROUPS)]
    results = [group_windows(y, group) for group in groups]
    return {m: np.stack([r[m] for r in results], axis=1) for m in METHODS}


def interval(num, den, draws=2000):
    num, den = num.sum(axis=0).astype(float), den.sum(axis=0).astype(float)
    rng = np.random.default_rng(1)
    picks = rng.integers(len(num), size=(draws, len(num)))
    total = den[picks].sum(axis=1)
    keep = total > 0
    if not keep.any():
        return "-"
    low, high = np.percentile(num[picks].sum(axis=1)[keep] / total[keep], [2.5, 97.5])
    return f"{100 * low:.0f}-{100 * high:.0f}%"


def main():
    check = sys.argv[1] == "--check"
    k = 5 if check else int(sys.argv[2])
    if check:
        panels = {"synthetic": synthetic()}
    else:
        panels = {p: load(Path(sys.argv[1]) / f"{p}.csv") for p in PANELS}
    print(f"\n### {k} places changed together\n\n{HEAD}")
    results = {}
    for p, (name, y) in enumerate(panels.items()):
        results[name] = study(y, k, p)
        for m in METHODS:
            e, s, _ = results[name][m]
            print(f"| {name} | {m} | {row(e, s)} |", flush=True)
    for m in METHODS if len(panels) > 1 else []:
        e, s = (np.concatenate([results[p][m][i].ravel() for p in panels]) for i in (0, 1))
        print(f"| pooled | {m} | {row(e, s)} |")

    print("\nWeighted at 10%:")
    passed = []
    for name in panels:
        e, s, single = results[name]["weighted"]
        answerable, scored, covered, _ = measures(e, s, 0.10)
        ok = (answerable.mean() >= 0.25 and scored.sum() > 0
              and covered.sum() / scored.sum() >= 0.90)
        passed += [name] if ok else []
        ratio = np.nanmedian(s / single)
        print(f"- {name}: {e.shape[1]} start dates; answerable {percent(answerable.sum(), answerable.size)} "
              f"({interval(answerable, np.ones_like(answerable))}), covered "
              f"{percent(covered.sum(), scored.sum())} ({interval(covered, scored)}): "
              f"{'pass' if ok else 'fail'}. Averaging cut s to {ratio:.2f} of one place's; "
              f"{1 / math.sqrt(k):.2f} if the noise were unrelated.")
    if not check and k == 5:
        print(f"\npasses: {passed}; go: {len(passed) >= 2}")


if __name__ == "__main__":
    main()
