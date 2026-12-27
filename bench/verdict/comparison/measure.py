#!/usr/bin/env python3
"""Would comparison series make a one-shot verdict usable?

    python3 -I bench/verdict/comparison/measure.py --check      # synthetic check
    python3 -I bench/verdict/comparison/measure.py PANELDIR     # from fetch.py

PROTOCOL, committed before any result on real data.

Units take turns as "treated"; the others in the panel are its comparisons. No
change is planted or known. Everything is in logs; values of zero or less are
missing.

Windows: the first starts on day 454 of a panel (the verdict's history), then
every 28 days while 28 days fit. No window is dropped for looking unusual, and
every one stays in the denominator of the answerable share.

Estimate at a start day o, using only days before o to fit anything:

  d = treated - c, where c combines the comparisons, each in units of its own
  mean over the 182 days before o (a comparison needs 90% of those days).
  e = mean over the 28 days of d minus the mean of d on the same weekday over
  the 91 days before o.

Methods, one setting each:

  none            c = 0
  equal           c = equal-weight mean of the comparisons' logs
  weighted        c = comparisons' logs with weights >= 0 summing to 1, least
                  squares against the treated series over the 182 days before o
  equal_drift     as equal, but d is forecast by weekday effects plus a straight
                  line fitted to the 182 days before o
  weighted_drift  the same with the weighted c

Uncertainty: s = root mean square of e at the 8 starts o-28, ..., o-224, each
computed as above from data before that start. Range e -/+ 2.306 s. A smallest
effect m is answerable when (2.306 + 0.842) s <= log(1 + m): the verdict's rule
without its inflation floor or its trend and season declines, so these shares
are if anything generous. Not answerable: the treated series has under 90% of
the 454 days, or a past block has under 21 usable days or under 60 baseline
days. Coverage is the share of answerable ranges containing zero, over windows
with at least 26 of the 28 days.

Go rule. A panel passes for a method when, with all its comparisons, at least
25% of windows are answerable at m = 0.10 and coverage among them is at least
90%. go = one single method (not a different one per panel), other than none,
passes in at least two of the panels cta, nyc_bikes and bdg2. The best method
is the one passing most panels, ties broken by the pooled answerable share. The
families inside series.csv (wikipedia, npm, mta) are reported but do not count:
they have been examined before. The runs with 5, 3 and 1 comparisons (5 random
draws per treated unit, the same for all its windows) are readouts only.

Intervals resample whole units and whole start dates (2,000 draws), since
windows share both. They say nothing about other cities or sites.
"""

import csv
import sys
from datetime import date, timedelta
from pathlib import Path

import numpy as np

HISTORY, BLOCK, BLOCKS, BASE, FIT = 454, 28, 8, 91, 182
T, Z = 2.306, 0.842
METHODS = ["none", "equal", "weighted", "equal_drift", "weighted_drift"]
PANELS = ["cta", "nyc_bikes", "bdg2"]
FAMILIES = ["wikipedia", "npm", "mta"]


def load(path, prefix=""):
    rows = [r for r in csv.DictReader(open(path)) if r["series"].startswith(prefix)]
    days = [date.fromisoformat(r["date"]) for r in rows]
    first, length = min(days), (max(days) - min(days)).days + 1
    units = sorted({r["series"] for r in rows})
    y = np.full((len(units), length), np.nan)
    for r, day in zip(rows, days):
        value = float(r["value"])
        if value > 0:
            y[units.index(r["series"]), (day - first).days] = np.log(value)
    return y


def project(v):
    """Euclidean projection onto the simplex."""
    u = np.sort(v)[::-1]
    css = np.cumsum(u) - 1.0
    k = np.nonzero(u > css / np.arange(1, len(v) + 1))[0][-1]
    return np.maximum(v - css[k] / (k + 1), 0.0)


def simplex_weights(x, y):
    """Least squares of y on the rows of x, both centred, weights on the simplex."""
    gram, target = x @ x.T, x @ y
    step = 1.0 / max(np.linalg.eigvalsh(gram)[-1], 1e-12)
    w = np.full(len(x), 1.0 / len(x))
    ahead, momentum = w, 1.0
    for _ in range(300):
        new = project(ahead - step * (gram @ ahead - target))
        after = (1 + np.sqrt(1 + 4 * momentum**2)) / 2
        ahead = new + (momentum - 1) / after * (new - w)
        w, momentum = new, after
    return w


def mean_rows(x):
    """Column means ignoring NaN; NaN where a column is all missing."""
    count = np.sum(~np.isnan(x), axis=0)
    with np.errstate(invalid="ignore"):
        return np.nansum(x, axis=0) / np.where(count, count, np.nan)


def errors_at(y, comps, o):
    """e for each method at start day o: {method: (e, days in e)} where usable."""
    a = o - FIT
    end = min(o + BLOCK, len(y))
    y_part = y[a:end]
    combined = {"none": np.zeros_like(y_part)}
    if len(comps):
        keep = comps[np.mean(~np.isnan(comps[:, a:o]), axis=1) >= 0.9]
        if len(keep):
            x = keep[:, a:end]
            x = x - np.nanmean(x[:, :FIT], axis=1, keepdims=True)
            equal = mean_rows(x)
            filled = np.where(np.isnan(x), equal, x)
            usable = ~np.isnan(y_part[:FIT]) & ~np.isnan(equal[:FIT])
            combined["equal"] = equal
            if usable.sum() >= BASE:
                xf, yf = filled[:, :FIT][:, usable], y_part[:FIT][usable]
                w = simplex_weights(xf - xf.mean(axis=1, keepdims=True), yf - yf.mean())
                combined["weighted"] = w @ filled
    weekday = np.arange(a, end) % 7
    time = (np.arange(a, end) - o) / 365.0
    design = np.column_stack([weekday[:, None] == np.arange(7), time]).astype(float)
    result = {}
    for name, c in combined.items():
        d = y_part - c
        seen = ~np.isnan(d)
        post = seen.copy()
        post[:FIT] = False
        base = seen.copy()
        base[:FIT - BASE] = False
        base[FIT:] = False
        if post.sum() == 0 or base.sum() < 60:
            continue
        overall = d[base].mean()
        level = np.array([
            d[base & (weekday == k)].mean() if np.any(base & (weekday == k)) else overall
            for k in range(7)])
        result[name] = ((d[post] - level[weekday[post]]).mean(), post.sum())
        if name != "none":
            train = seen.copy()
            train[FIT:] = False
            beta = np.linalg.lstsq(design[train], d[train], rcond=None)[0]
            result[name + "_drift"] = ((d[post] - design[post] @ beta).mean(), post.sum())
    return result


def windows(y, comparisons):
    """Per method, arrays unit x window of e and s. NaN where not usable.

    `comparisons(i)` gives the list of comparison index sets for treated unit i;
    results are stacked over those sets along the first axis.
    """
    units, length = y.shape
    starts = list(range(HISTORY, length - BLOCK + 1, BLOCK))
    grid = list(range(HISTORY - BLOCKS * BLOCK, starts[-1] + 1, BLOCK))
    sets = [comparisons(i) for i in range(units)]
    shape = (len(sets[0]), units, len(starts))
    out = {m: (np.full(shape, np.nan), np.full(shape, np.nan)) for m in METHODS}
    for i in range(units):
        for k, chosen in enumerate(sets[i]):
            at = {o: errors_at(y[i], y[chosen], o) for o in grid}
            for j, o in enumerate(starts):
                if np.mean(~np.isnan(y[i, o - HISTORY:o])) < 0.9:
                    continue
                for m in METHODS:
                    past = [at[o - b * BLOCK].get(m) for b in range(1, BLOCKS + 1)]
                    if any(p is None or p[1] < 21 for p in past):
                        continue
                    out[m][1][k, i, j] = np.sqrt(np.mean([p[0] ** 2 for p in past]))
                    now = at[o].get(m)
                    if now is not None and now[1] >= 26:
                        out[m][0][k, i, j] = now[0]
    return out


def measures(e, s, m):
    answerable = (T + Z) * s <= np.log1p(m)
    scored = answerable & ~np.isnan(e)
    with np.errstate(invalid="ignore"):
        covered = scored & (np.abs(e) <= T * s)
        wrong = scored & ((e - T * s >= np.log1p(m)) | (e + T * s <= np.log1p(-m)))
    return answerable, scored, covered, wrong


def interval(num, den, draws=2000):
    """Pigeonhole bootstrap of sum(num)/sum(den) over units and start dates."""
    num, den = num.sum(axis=0).astype(float), den.sum(axis=0).astype(float)
    rng = np.random.default_rng(1)
    units, dates = num.shape
    out = []
    for _ in range(draws):
        u = np.bincount(rng.integers(units, size=units), minlength=units)
        d = np.bincount(rng.integers(dates, size=dates), minlength=dates)
        total = u @ den @ d
        if total:
            out.append(u @ num @ d / total)
    return np.percentile(out, [2.5, 97.5]) if out else (np.nan, np.nan)


def percent(num, den):
    return "-" if not den else f"{100 * num / den:.1f}%"


def row(e, s):
    cells = []
    for m in (0.10, 0.20):
        answerable, scored, covered, wrong = measures(e, s, m)
        cells.append(f"{percent(answerable.sum(), answerable.size)} | "
                     f"{percent(covered.sum(), scored.sum())} ({covered.sum()}/{scored.sum()}) | "
                     f"{wrong.sum()}")
    fitted = ~np.isnan(s) & ~np.isnan(e)
    with np.errstate(invalid="ignore"):
        all_covered = (fitted & (np.abs(e) <= T * s)).sum()
    median = 100 * np.nanmedian(s)
    rmse = 100 * np.sqrt(np.nanmean(e**2))
    return f"{cells[0]} | {cells[1]} | {percent(all_covered, fitted.sum())} | {median:.1f} | {rmse:.1f}"


HEADER = ("| panel | method | answerable 10% | coverage | wrong | answerable 20% | coverage | "
          "wrong | coverage, all | median s % | rmse % |\n|" + "---|" * 11)


def all_others(units):
    return lambda i: [[u for u in range(units) if u != i]]


def few(units, panel, count, draws=5):
    def pick(i):
        others = [u for u in range(units) if u != i]
        return [sorted(np.random.default_rng([panel, i, count, d]).choice(
            others, count, replace=False)) for d in range(draws)]
    return pick


def synthetic():
    rng = np.random.default_rng(3)
    units, days = 20, 1096
    shared = np.cumsum(rng.normal(0, 0.03, days)) + 0.3 * (np.arange(days) % 7 == 0)
    return 5 + shared + rng.normal(0, 0.15, (units, days))


def main():
    if sys.argv[1] == "--check":
        y = synthetic()
        print(HEADER)
        for m, (e, s) in windows(y, all_others(len(y))).items():
            print(f"| synthetic | {m} | {row(e, s)} |")
        return

    paths = Path(sys.argv[1])
    series = Path(__file__).resolve().parents[2] / "placebo_audit" / "series.csv"
    panels = {p: load(paths / f"{p}.csv") for p in PANELS}
    panels |= {f: load(series, f + "_") for f in FAMILIES}
    results = {}
    print(HEADER)
    for name, y in panels.items():
        results[name] = windows(y, all_others(len(y)))
        for m, (e, s) in results[name].items():
            print(f"| {name} | {m} | {row(e, s)} |", flush=True)
    for m in METHODS:
        e = np.concatenate([results[p][m][0].ravel() for p in PANELS])
        s = np.concatenate([results[p][m][1].ravel() for p in PANELS])
        print(f"| pooled 3 panels | {m} | {row(e, s)} |")

    print("\nPanels:")
    for name, y in panels.items():
        starts = len(results[name]["none"][0][0, 0])
        print(f"- {name}: {y.shape[0]} units, {y.shape[1]} days, {starts} start dates, "
              f"{y.shape[0] * starts} windows, {100 * np.isnan(y).mean():.1f}% of unit-days missing")

    print("\n95% intervals at m = 0.10 (answerable share; coverage) and the pass rule:")
    passes = {m: [] for m in METHODS}
    for name in panels:
        for m in METHODS:
            e, s = results[name][m]
            answerable, scored, covered, _ = measures(e, s, 0.10)
            share = interval(answerable, np.ones_like(answerable))
            cover = interval(covered, scored)
            ok = (answerable.mean() >= 0.25 and scored.sum() > 0
                  and covered.sum() / scored.sum() >= 0.90)
            if ok:
                passes[m].append(name)
            print(f"- {name} {m}: {100 * share[0]:.0f}-{100 * share[1]:.0f}%; "
                  f"{100 * cover[0]:.0f}-{100 * cover[1]:.0f}%; {'pass' if ok else 'fail'}")

    pooled = {m: np.concatenate([measures(*results[p][m], 0.10)[0].ravel() for p in PANELS]).mean()
              for m in METHODS}
    counted = {m: [p for p in passes[m] if p in PANELS] for m in METHODS if m != "none"}
    best = max(counted, key=lambda m: (len(counted[m]), pooled[m]))
    print(f"\nbest method: {best}; passes {counted[best]}; go: {len(counted[best]) >= 2}")

    print("\nFewer comparisons (random draws):")
    print(HEADER)
    for p, (name, y) in enumerate(panels.items()):
        for count in (5, 3, 1):
            if count >= len(y) - 1:
                continue
            res = windows(y, few(len(y), p, count))
            for m in METHODS[1:]:
                e, s = res[m]
                print(f"| {name}, {count} | {m} | {row(e, s)} |", flush=True)
            results[f"{name}:{count}"] = res
    for count in (5, 3, 1):
        for m in METHODS[1:]:
            e = np.concatenate([results[f"{p}:{count}"][m][0].ravel() for p in PANELS])
            s = np.concatenate([results[f"{p}:{count}"][m][1].ravel() for p in PANELS])
            print(f"| pooled 3 panels, {count} | {m} | {row(e, s)} |")


if __name__ == "__main__":
    main()
