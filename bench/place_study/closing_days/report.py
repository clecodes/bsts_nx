#!/usr/bin/env python3
"""Scores the closing-day test with ../report.py and the rules in PROTOCOL.md. Needs numpy.

    python3 -I bench/place_study/closing_days/report.py ROWS.csv...
    python3 -I bench/place_study/closing_days/report.py --rules       # can they be passed?
"""

import importlib.util
import sys
import tempfile
from pathlib import Path

import numpy as np

spec = importlib.util.spec_from_file_location("base", Path(__file__).resolve().parent.parent / "report.py")
base = importlib.util.module_from_spec(spec)
spec.loader.exec_module(base)

PANELS = ["cta_bus", "austin_parking"]
SMALL = 0.30


def check_rules(data):
    """A list of (rule, value, holds)."""
    def rate(field, mask):
        return 100 * data[field][mask].mean() if mask.any() else float("nan")

    masks = {p: data["panel"] == p for p in PANELS}
    small = (data["promise"] <= SMALL) & np.isin(data["panel"], PANELS)
    rules = []
    for field, low, high in (("covered", 93, 100), ("detected", 76, 93)):
        value = np.mean([rate(field, mask) for mask in masks.values()])
        rules.append((f"{field}, mean of the two panels, {low}-{high}%", value, low <= value <= high))
    for p, mask in masks.items():
        for field, low in (("covered", 89), ("detected", 70)):
            value = rate(field, mask)
            rules.append((f"{field}, {p}, at least {low}%", value, value >= low))
        value = data["answered"].get(p, 0)
        rules.append((f"plans later answered, {p}, at least 85%", value, value >= 85))
        for name, missed in (("rise", data["error"] < -base.Z * data["sd"]),
                             ("fall", data["error"] > base.Z * data["sd"])):
            value = 100 * (1 - missed[mask].mean()) if mask.any() else float("nan")
            rules.append((f"a {name} detected, {p}, at least 65%", value, value >= 65))
        # The simulation does not record the study length.
        for weeks in (2, 4, 8) if "weeks" in data else ():
            count = int((mask & (data["weeks"] == weeks)).sum())
            rules.append((f"judgements, {p}, {weeks} weeks, at least 300", count, count >= 300))
        count = int(mask.sum())
        rules.append((f"judgements, {p}, at least 1500", count, count >= 1500))
    count = int(small.sum())
    rules.append((f"judgements promising {SMALL:.0%} or less, at least 200", count, count >= 200))
    for field, low in (("covered", 90), ("detected", 72)):
        value = rate(field, small)
        rules.append((f"{field}, those judgements, at least {low}%", value, value >= low))
    return rules


def toy(rng, understate):
    """The two three-year panels of the simulation in ../report.py, renamed."""
    data = base.toy(rng, understate)
    names = {"mta_complexes": PANELS[0], "cta_second": PANELS[1]}
    keep = data["panel"] != "melbourne"
    data = {k: v[keep] for k, v in data.items() if k != "answered"}
    data["panel"] = np.array([names[p] for p in data["panel"]])
    data["answered"] = dict.fromkeys(PANELS, 100.0)
    return data


def operating(repeats=20):
    for name, understate in (("correct", 1.0), ("sd understated 1.25 times", 1.25),
                             ("sd understated 1.5 times", 1.5), ("sd overstated twice", 0.5)):
        passed = sum(all(ok for _, _, ok in
                         check_rules(base.score(toy(np.random.default_rng([11, r]), understate))))
                     for r in range(repeats))
        print(f"{name}: passes {passed} of {repeats}", flush=True)


def main():
    if sys.argv[1] == "--rules":
        operating()
        return
    parts = [Path(path).read_text().splitlines() for path in sys.argv[1:]]
    with tempfile.NamedTemporaryFile("w", suffix=".csv") as rows:
        rows.write("\n".join(parts[0][:1] + [line for part in parts for line in part[1:]]) + "\n")
        rows.flush()
        data, dropped = base.read(rows.name)
    print(f"{len(data['error'])} judgements, {dropped} without an answer.\n")
    print("Cells are coverage % / detection % (judgements), by the size promised as detectable.\n")
    print("| | median promise | up to 10% | 10-20% | 20-40% | over 40% | all |\n|" + "---|" * 7)
    base.line("**all**", data, np.ones(len(data["error"]), bool))
    for key in ("panel", "places", "weeks"):
        for value in dict.fromkeys(data[key].tolist()):
            base.line(f"{key} {value}", data, data[key] == value)
    print("\n| Rule | Value | Holds |\n|---|---|---|")
    rules = check_rules(data)
    for rule, value, ok in rules:
        print(f"| {rule} | {value:.1f} | {'yes' if ok else 'NO'} |")
    print(f"\nResult: {'PASS' if all(ok for _, _, ok in rules) else 'FAIL'}")


if __name__ == "__main__":
    main()
