#!/usr/bin/env python3
"""Scores the output of run.exs. Needs numpy.

    python3 -I bench/place_study/report.py ROWS.csv            # development
    python3 -I bench/place_study/report.py ROWS.csv --final    # with the pass rules
    python3 -I bench/place_study/report.py --rules             # can they be passed?

Nothing was changed in this data, so every error is taken as noise.

coverage   share of 95% ranges that contain zero.
detection  share of times an effect of exactly the size promised by `plan/2`
           would have given a range entirely on its own side of zero. A rise shifts the error by the
           promised size, so it is missed when error < -0.842 sd, and a fall when
           error > 0.842 sd; the two are averaged.
"""

import csv
import sys

import numpy as np

T = [2.776, 2.571, 2.447, 2.365, 2.306, 2.262, 2.228, 2.201, 2.179, 2.160, 2.145, 2.131, 2.120,
     2.110, 2.101, 2.093, 2.086, 2.080, 2.074, 2.069, 2.064, 2.060, 2.056, 2.052, 2.048, 2.045,
     2.042]
Z = 0.8416212335729143
BINS = [(0, 0.10), (0.10, 0.20), (0.20, 0.40), (0.40, 1e9), (0, 1e9)]


def read(path):
    kept, dropped, planned = [], 0, {}
    for r in csv.DictReader(open(path)):
        if r["sd"]:
            planned.setdefault(r["panel"], []).append(bool(r["error"]))
        if r["error"] and r["sd"]:
            periods = int(r["periods"])
            kept.append((r["panel"], int(r["places"]), int(r["group"]), int(r["day"]),
                         int(r["weeks"]), float(r["error"]), float(r["sd"]),
                         T[min(periods, 30) - 4]))
        else:
            dropped += 1
    panel, places, group, day, weeks, error, sd, t = map(np.array, zip(*kept))
    data = dict(panel=panel, places=places, group=group, day=day, weeks=weeks, error=error,
                sd=sd, t=t)
    data = score(data)
    data["answered"] = {p: 100 * np.mean(a) for p, a in planned.items()}
    return data, dropped


def line(name, data, mask):
    cells = []
    for low, high in BINS:
        m = mask & (data["promise"] > low) & (data["promise"] <= high)
        n = m.sum()
        cells.append(f"{100 * data['covered'][m].mean():.1f} / {100 * data['detected'][m].mean():.1f} ({n})"
                     if n else "-")
    promise = f"{100 * np.median(data['promise'][mask]):.0f}%" if mask.any() else "-"
    print(f"| {name} | {promise} | " + " | ".join(cells) + " |")


NEW_SOURCES, REPLICATE = ["melbourne", "mta_complexes"], "cta_second"


def check_rules(data):
    """The pass rules of PROTOCOL.md: a list of (rule, value, holds)."""
    def rate(field, mask):
        return 100 * data[field][mask].mean() if mask.any() else float("nan")

    masks = {p: data["panel"] == p for p in NEW_SOURCES + [REPLICATE]}
    small = (data["promise"] <= 0.20) & np.isin(data["panel"], NEW_SOURCES)
    rules = []
    for field, low, high in (("covered", 93, 100), ("detected", 76, 93)):
        value = np.mean([rate(field, masks[p]) for p in NEW_SOURCES])
        rules.append((f"{field}, mean of the two new sources, {low}-{high}%", value,
                      low <= value <= high))
    for p, mask in masks.items():
        for field, low in (("covered", 89), ("detected", 70)):
            value = rate(field, mask)
            rules.append((f"{field}, {p}, at least {low}%", value, value >= low))
        value = data["answered"].get(p, 0)
        rules.append((f"plans later answered, {p}, at least 85%", value, value >= 85))
    count = int((small).sum())
    rules.append(("judgements promising 20% or less in the new sources, at least 200", count,
                  count >= 200))
    for field, low in (("covered", 90), ("detected", 72)):
        value = rate(field, small)
        rules.append((f"{field}, those judgements, at least {low}%", value, value >= low))
    return rules


def toy(rng, understate):
    """Three panels of autocorrelated noise judged the way PlaceStudy does."""
    parts = []
    for panel, days in (("melbourne", 731), ("mta_complexes", 1096), ("cta_second", 1096)):
        units = 20
        shocks = rng.normal(size=(units, days + 60)) + 0.3 * rng.normal(size=(1, days + 60))
        slow = np.zeros_like(shocks)
        for i in range(1, days + 60):
            slow[:, i] = 0.95 * slow[:, i - 1] + 0.1 * shocks[:, i]
        size = np.exp(rng.normal(0, 0.4, (units, 1))) * 0.09
        gap = size * (slow + rng.normal(size=slow.shape))[:, 60:]
        total = np.concatenate([np.zeros((units, 1)), np.cumsum(gap, axis=1)], axis=1)
        drawn = {}
        for places in (1, 3, 5):
            for g in range(20):
                order = rng.permutation(units) if places > 1 else np.roll(np.arange(units), -g)
                drawn[places, g] = order[:units // places * places].reshape(-1, places)
        for weeks in (2, 4, 8):
            h = 7 * weeks
            starts = np.arange(182, days - h + 1, 7)
            single = ((total[:, starts + h] - total[:, starts]) / h
                      - (total[:, starts] - total[:, starts - 91]) / 91)
            for places in (1, 3, 5):
                for g in range(20):
                    errors = single[drawn[places, g]].mean(axis=1)
                    for at in range(455, days - h + 1, 28):
                        past = errors[:, starts + h <= at]
                        periods = (past.shape[1] - 1) // weeks + 1
                        if periods < 4:
                            continue
                        squares = (past**2).mean(axis=1)
                        sd = np.sqrt((periods * squares[0] + 4 * np.median(squares[1:]))
                                     / (periods + 4)) / understate
                        parts.append((panel, errors[0, (at - 182) // 7], sd,
                                      T[min(periods, 30) - 4]))
    panel, error, sd, t = map(np.array, zip(*parts))
    return dict(panel=panel, error=error, sd=sd, t=t,
                answered=dict.fromkeys(NEW_SOURCES + [REPLICATE], 100.0))


def score(data):
    data["promise"] = np.expm1((data["t"] + Z) * data["sd"])
    data["covered"] = np.abs(data["error"]) <= data["t"] * data["sd"]
    data["detected"] = ((data["error"] > -Z * data["sd"]).astype(float)
                        + (data["error"] < Z * data["sd"])) / 2
    return data


def operating(repeats=40):
    for name, understate in (("correct", 1.0), ("sd understated 1.25 times", 1.25),
                             ("sd understated 1.5 times", 1.5), ("sd overstated twice", 0.5)):
        runs = [check_rules(score(toy(np.random.default_rng([7, r]), understate)))
                for r in range(repeats)]
        passed = sum(all(ok for _, _, ok in rules) for rules in runs)
        print(f"{name}: passes {passed} of {repeats}")
        for i, (rule, _, _) in enumerate(runs[0]):
            values = [rules[i][1] for rules in runs]
            held = sum(rules[i][2] for rules in runs)
            print(f"  {held:3d}/{repeats}  {rule}  (median {np.median(values):.0f})")


def main():
    if sys.argv[1] == "--rules":
        operating()
        return
    data, dropped = read(sys.argv[1])
    print(f"{len(data['error'])} judgements, {dropped} without an answer.\n")
    print("Cells are coverage % / detection % (judgements), by the size promised as detectable.\n")
    print("| | median promise | up to 10% | 10-20% | 20-40% | over 40% | all |\n|" + "---|" * 7)
    everything = np.ones(len(data["error"]), bool)
    line("**all**", data, everything)
    for key in ("panel", "places", "weeks"):
        for value in dict.fromkeys(data[key].tolist()):
            line(f"{key} {value}", data, data[key] == value)
    for panel in dict.fromkeys(data["panel"].tolist()):
        for places in (1, 3, 5):
            for weeks in (2, 4, 8):
                m = (data["panel"] == panel) & (data["places"] == places) & (data["weeks"] == weeks)
                if m.any():
                    line(f"{panel}, {places} places, {weeks} weeks", data, m)
    if "--final" in sys.argv:
        print("\n| Rule | Value | Holds |\n|---|---|---|")
        rules = check_rules(data)
        for rule, value, ok in rules:
            print(f"| {rule} | {value:.1f} | {'yes' if ok else 'NO'} |")
        print(f"\nResult: {'PASS' if all(ok for _, _, ok in rules) else 'FAIL'}")


if __name__ == "__main__":
    main()
