#!/usr/bin/env python3
"""Downloads the panels for the one final test of closing days in BstsNx.PlaceStudy.

    python3 -I bench/place_study/closing_days/fetch.py ids       # days present only; writes units.json
    python3 -I bench/place_study/closing_days/fetch.py values    # the values, for those units

Units are picked by id and by which days have data, never by value: the first 20 ids
that have data on at least 90% of each weekday they should be open, and on at most a
quarter of each weekday they should be closed.

cta_bus         Chicago Transit Authority bus rides by route, data.cityofchicago.org
                jyb9-n7fm (City of Chicago terms of use), 2023-2025. Routes that run
                Monday to Friday. A day with no rides is a day without data.
austin_parking  Money paid by phone or web for street parking by zone,
                datahub.austintexas.gov 5bb2-gtef (public domain), July 2022 to June
                2025; later payments have no zone. Zones that charge Monday to Saturday. A day
                that adds up to nothing is a day without data.
"""

import csv
import hashlib
import json
import subprocess
import sys
import urllib.parse
from concurrent.futures import ThreadPoolExecutor
from datetime import date, timedelta
from pathlib import Path

HERE = Path(__file__).resolve().parent
UNITS = 20
PERIODS = {"cta_bus": ("2023-01-01", "2025-12-31"),
           "austin_parking": ("2022-07-01", "2025-06-30")}
# Monday is 0.
OPEN = {"cta_bus": range(5), "austin_parking": range(6)}
CTA = ("data.cityofchicago.org", "jyb9-n7fm")
AUSTIN = ("datahub.austintexas.gov", "5bb2-gtef")


def soda(source, **query):
    params = urllib.parse.urlencode({f"${k}": v for k, v in query.items()})
    command = ["curl", "-sSfL", "-A", "time-series-benchmark/0.1", "--max-time", "300",
               "--retry", "3", f"https://{source[0]}/resource/{source[1]}.json?{params}"]
    done = subprocess.run(command, capture_output=True, text=True)
    if done.returncode != 0:
        raise RuntimeError(done.stderr.strip().splitlines()[-1])
    rows = json.loads(done.stdout)
    if len(rows) >= int(query["limit"]):
        raise RuntimeError(f"{source[1]}: result hit the row limit")
    return rows


def between(column, start, end):
    return f"{column} >= '{start}T00:00:00' AND {column} <= '{end}T23:59:59'"


def days(name):
    start, end = map(date.fromisoformat, PERIODS[name])
    return [start + timedelta(days=i) for i in range((end - start).days + 1)]


def cta_bus(select, extra=""):
    return soda(CTA, select=select, limit="500000",
                where=between("date", *PERIODS["cta_bus"]) + " AND rides > 0" + extra)


def austin(select, extra=""):
    """Rows by zone and day, asked for a month at a time."""
    months = sorted({day.replace(day=1) for day in days("austin_parking")})

    def month(first):
        last = (first + timedelta(days=31)).replace(day=1) - timedelta(days=1)
        return soda(AUSTIN, select=select, group="zone_id, day", having="sum(amount) > 0", limit="50000",
                    where=between("start_time", first, last) + " AND zone_id IS NOT NULL "
                    "AND source in('Passport - app','Passport - web')" + extra)

    with ThreadPoolExecutor(3) as pool:
        return [row for rows in pool.map(month, months) for row in rows]


def pick(name, cells):
    total = [0] * 7
    for day in days(name):
        total[day.weekday()] += 1
    seen = {}
    for unit, day in cells:
        seen.setdefault(unit, [0] * 7)[date.fromisoformat(day).weekday()] += 1
    chosen = [unit for unit, counts in seen.items()
              if all(n >= 0.9 * t if w in OPEN[name] else n <= 0.25 * t
                     for w, (n, t) in enumerate(zip(counts, total)))]
    return sorted(chosen)[:UNITS]


def ids():
    cells = {
        "cta_bus": {(r["route"], r["date"][:10]) for r in cta_bus("route, date")},
        "austin_parking": {(r["zone_id"], r["day"][:10])
                           for r in austin("zone_id, date_trunc_ymd(start_time) AS day")},
    }
    units = {name: pick(name, found) for name, found in cells.items()}
    (HERE / "units.json").write_text(json.dumps(units, indent=1) + "\n")
    for name, chosen in units.items():
        print(f"{name}: {len(chosen)} units: {' '.join(chosen)}")


def values():
    units = json.loads((HERE / "units.json").read_text())
    listed = {name: ",".join(f"'{unit}'" for unit in chosen) for name, chosen in units.items()}

    rows = cta_bus("route, date, rides", f" AND route in({listed['cta_bus']})")
    if len({(r["route"], r["date"][:10]) for r in rows}) != len(rows):
        raise RuntimeError("cta_bus: a route has two rows for one day")
    panels = {"cta_bus": {(r["route"], r["date"][:10]): r["rides"] for r in rows}}

    rows = austin("zone_id, date_trunc_ymd(start_time) AS day, sum(amount) AS total",
                  f" AND zone_id in({listed['austin_parking']})")
    panels["austin_parking"] = {(r["zone_id"], r["day"][:10]): r["total"] for r in rows}

    for name, cells in panels.items():
        if pick(name, cells) != units[name]:
            raise RuntimeError(f"{name}: the source no longer covers the chosen places and dates")

    out = HERE / "final"
    out.mkdir(exist_ok=True)
    lines = []
    for name, cells in panels.items():
        path = out / f"{name}.csv"
        with open(path, "w", newline="") as file:
            writer = csv.writer(file, lineterminator="\n")
            writer.writerow(["series", "date", "value"])
            for (unit, day), value in sorted(cells.items()):
                writer.writerow([f"{name}_{unit}", day, f"{float(value):.10g}"])
        count = len({unit for unit, _ in cells})
        digest = hashlib.sha256(path.read_bytes()).hexdigest()
        lines.append(f"{digest}  {name}.csv  {count} units, {len(cells)} unit-days")
    (HERE / "final.sha256").write_text("\n".join(lines) + "\n")
    print("\n".join(lines))


if __name__ == "__main__":
    {"ids": ids, "values": values}[sys.argv[1]]()
