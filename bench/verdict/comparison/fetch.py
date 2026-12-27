#!/usr/bin/env python3
"""Downloads the development panels for the comparison-series feasibility study.

    python3 -I bench/verdict/comparison/fetch.py OUTDIR

Writes OUTDIR/{cta,nyc_bikes,bdg2}.csv (series,date,value). OUTDIR should be a
temporary directory; the panels are not kept in the repository. Every unit is
picked by a rule on ids, names and the number of days present, never on values.

cta        Chicago Transit Authority 'L' station entries, data.cityofchicago.org
           5neh-572f (City of Chicago terms of use). The first 20 station_id
           with at least 95% of days present, 2023-01-01 to 2025-12-31.
nyc_bikes  NYC DOT bicycle counters, data.cityofnewyork.us uczf-rk3c with names
           from smn3-rzf9 (no licence stated). Counters whose name has none of
           DROP_WORDS, one per physical counter serial (smallest id); of those,
           the first 20 ids with at least 95% of days present, 2023-2025.
bdg2       Building Data Genome Project 2, cleaned electricity meters
           (github.com/buds-lab, CC BY-SA 4.0), 2016-2017. 'Education' buildings
           at the first site_id (alphabetical) that has at least 20 of them;
           the first 20 building_id with at least 95% of days present. A day is
           present with 20 or more hourly readings, scaled to 24 hours.

RESERVED for a final test. Named here and never to be downloaded or viewed
before the design is frozen:

- CTA 'L' stations: the eligible station_id ranked 21 to 40 by the cta rule.
- Melbourne pedestrian counters (data.melbourne.vic.gov.au,
  pedestrian-counting-system-monthly-counts-per-hour, CC BY): the first 20
  location_id with at least 95% of days present in the two years published.
- MTA subway hourly ridership (data.ny.gov wujg-7c2s): the first 20
  station_complex_id with at least 95% of days present, 2022-2024.

The electricity file holds every BDG2 site, so none of BDG2 can be reserved.
"""

import csv
import hashlib
import io
import json
import subprocess
import sys
import urllib.parse
from datetime import date
from pathlib import Path

START, END = "2023-01-01", "2025-12-31"
DAYS = (date.fromisoformat(END) - date.fromisoformat(START)).days + 1
UNITS = 20
DROP_WORDS = ["peds", "test", "calibration", "interference", "comprehensive",
              "display", "2012", "2013"]
BDG2 = "https://media.githubusercontent.com/media/buds-lab/building-data-genome-project-2/master/data/"


def get(url):
    command = ["curl", "-sSfL", "-A", "time-series-benchmark/0.1",
               "--max-time", "300", "--retry", "3", url]
    done = subprocess.run(command, capture_output=True, text=True)
    if done.returncode != 0:
        raise RuntimeError(done.stderr.strip().splitlines()[-1])
    return done.stdout


def soda(host, dataset, **query):
    params = urllib.parse.urlencode({f"${k}": v for k, v in query.items()})
    rows = json.loads(get(f"https://{host}/resource/{dataset}.json?{params}"))
    if len(rows) >= int(query.get("limit", 1000)):
        raise RuntimeError(f"{dataset}: result hit the row limit")
    return rows


def between(column):
    return f"{column} >= '{START}T00:00:00' AND {column} <= '{END}T23:59:59'"


def cta():
    host, dataset = "data.cityofchicago.org", "5neh-572f"
    present = soda(host, dataset, select="station_id, count(distinct date) as n",
                   where=between("date"), group="station_id", limit="5000")
    ids = sorted(int(r["station_id"]) for r in present if int(r["n"]) >= 0.95 * DAYS)[:UNITS]
    rows = soda(host, dataset, select="station_id, date, rides",
                where=between("date") + f" AND station_id in({','.join(map(str, ids))})",
                limit="100000")
    return {(f"cta_{r['station_id']}", r["date"][:10]): float(r["rides"]) for r in rows}


def nyc_bikes():
    host = "data.cityofnewyork.us"
    counters = soda(host, "smn3-rzf9", limit="5000")
    seen, keep = set(), []
    for c in sorted(counters, key=lambda c: int(c["id"])):
        serial = c.get("counter") or c["id"]
        if any(word in c["name"].lower() for word in DROP_WORDS) or serial in seen:
            continue
        seen.add(serial)
        keep.append(c["id"])
    listed = ",".join(f"'{i}'" for i in keep)
    present = soda(host, "uczf-rk3c", select="id, date_trunc_ymd(date) as d",
                   where=between("date") + f" AND id in({listed})",
                   group="id, d", limit="100000")
    days = {}
    for r in present:
        days[r["id"]] = days.get(r["id"], 0) + 1
    ids = sorted((i for i, n in days.items() if n >= 0.95 * DAYS), key=int)[:UNITS]
    listed = ",".join(f"'{i}'" for i in ids)
    rows = soda(host, "uczf-rk3c", select="id, date_trunc_ymd(date) as d, sum(counts) as n",
                where=between("date") + f" AND id in({listed})", group="id, d", limit="100000")
    return {(f"bike_{r['id']}", r["d"][:10]): float(r["n"]) for r in rows if r.get("n")}


def bdg2():
    meta = list(csv.DictReader(io.StringIO(get(
        "https://raw.githubusercontent.com/buds-lab/building-data-genome-project-2/"
        "master/data/metadata/metadata.csv"))))
    education = [m for m in meta
                 if m["primaryspaceusage"] == "Education" and m["electricity"] == "Yes"]
    by_site = {}
    for m in education:
        by_site.setdefault(m["site_id"], []).append(m["building_id"])
    site = min(s for s, b in by_site.items() if len(b) >= UNITS)
    wanted = sorted(by_site[site])
    totals = {}
    for row in csv.DictReader(io.StringIO(get(BDG2 + "meters/cleaned/electricity_cleaned.csv"))):
        day = row["timestamp"][:10]
        for building in wanted:
            if row[building]:
                total, hours = totals.get((building, day), (0.0, 0))
                totals[building, day] = (total + float(row[building]), hours + 1)
    values = {k: total * 24 / hours for k, (total, hours) in totals.items() if hours >= 20}
    days = len({day for _, day in values})
    present = [b for b in wanted if sum((b, d) in values for d in {d for _, d in values}) >= 0.95 * days]
    chosen = set(present[:UNITS])
    print(f"bdg2 site {site}, {len(wanted)} education meters, {days} days")
    return {(b, d): v for (b, d), v in values.items() if b in chosen}


def main():
    out = Path(sys.argv[1])
    out.mkdir(parents=True, exist_ok=True)
    for name, panel in [("cta", cta), ("nyc_bikes", nyc_bikes), ("bdg2", bdg2)]:
        values = panel()
        path = out / f"{name}.csv"
        with open(path, "w", newline="") as file:
            writer = csv.writer(file, lineterminator="\n")
            writer.writerow(["series", "date", "value"])
            for (unit, day), value in sorted(values.items()):
                writer.writerow([unit, day, f"{value:.10g}"])
        units = sorted({u for u, _ in values})
        digest = hashlib.sha256(path.read_bytes()).hexdigest()[:16]
        print(f"{name}: {len(units)} units, {len(values)} unit-days, sha256 {digest}")
        print("  " + " ".join(units))


if __name__ == "__main__":
    main()
