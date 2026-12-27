#!/usr/bin/env python3
"""Downloads the panels for the one final test of BstsNx.PlaceStudy.

    python3 -I bench/place_study/fetch.py ids       # day counts only; writes units.json
    python3 -I bench/place_study/fetch.py values    # the values, for those units

The sources were reserved in bench/verdict/comparison/fetch.py before any value was
seen. Units are picked by id and by the number of days present, never by value:
the first 20 with at least 95% of the days.

melbourne      Hourly pedestrian counts, data.melbourne.vic.gov.au
               pedestrian-counting-system-monthly-counts-per-hour (CC BY). Only the
               last two years are published. Hours with nobody are left out (mostly 1 to 4 am),
               so a day counts when it has at least 20 hourly rows.
mta_complexes  Subway entries by station complex, data.ny.gov wujg-7c2s (no
               licence stated), 2022-2024. A day needs 20 hours too.
cta_second     Chicago Transit Authority station entries, data.cityofchicago.org
               5neh-572f (City of Chicago terms of use), 2023-2025: eligible
               station_id ranked 21 to 40. The first 20 were development data.
"""

import csv
import hashlib
import io
import json
import subprocess
import sys
import urllib.parse
from concurrent.futures import ThreadPoolExecutor
from datetime import date, timedelta
from pathlib import Path

HERE = Path(__file__).resolve().parent
UNITS = 20
PERIODS = {
    "melbourne": ("2024-12-28", "2026-12-25"),
    "mta_complexes": ("2022-01-01", "2024-12-31"),
    "cta_second": ("2023-01-01", "2025-12-31"),
}
MELBOURNE = ("https://data.melbourne.vic.gov.au/api/explore/v2.1/catalog/datasets/"
             "pedestrian-counting-system-monthly-counts-per-hour/exports/csv?")
CTA = ("data.cityofchicago.org", "5neh-572f")
MTA = ("data.ny.gov", "wujg-7c2s")


def get(url):
    command = ["curl", "-sSfL", "-A", "time-series-benchmark/0.1",
               "--max-time", "600", "--retry", "3", url]
    done = subprocess.run(command, capture_output=True, text=True)
    if done.returncode != 0:
        raise RuntimeError(done.stderr.strip().splitlines()[-1])
    return done.stdout


def soda(source, **query):
    params = urllib.parse.urlencode({f"${k}": v for k, v in query.items()})
    rows = json.loads(get(f"https://{source[0]}/resource/{source[1]}.json?{params}"))
    if len(rows) >= int(query["limit"]):
        raise RuntimeError(f"{source[1]}: result hit the row limit")
    return rows


def melbourne(select, extra=""):
    start, end = PERIODS["melbourne"]
    where = f"sensing_date >= date'{start}' and sensing_date <= date'{end}'{extra}"
    text = get(MELBOURNE + urllib.parse.urlencode(
        {"select": select, "where": where, "group_by": "location_id, sensing_date",
         "delimiter": ","}))
    return list(csv.DictReader(io.StringIO(text.lstrip("\ufeff"))))


def between(column, start, end):
    return f"{column} >= '{start}T00:00:00' AND {column} <= '{end}T23:59:59'"


MTA_HOURS = ("station_complex_id, date_trunc_ymd(transit_timestamp) as day, "
             "count(distinct transit_timestamp) as n")


def pick(name, days, skip=0):
    start, end = map(date.fromisoformat, PERIODS[name])
    needed = 0.95 * ((end - start).days + 1)
    ranked = sorted(int(unit) for unit, n in days.items() if n >= needed)
    return [str(unit) for unit in ranked[skip:skip + UNITS]]


def mta(select, extra=""):
    """Rows by complex and day. Asking for named hours is quick; a date range is not."""
    start, end = map(date.fromisoformat, PERIODS["mta_complexes"])
    days = [start + timedelta(days=i) for i in range((end - start).days + 1)]

    def chunk(first):
        hours = ",".join(f"'{day}T{hour:02d}:00:00'"
                         for day in days[first:first + 4] for hour in range(24))
        return soda(MTA, select=select, group="station_complex_id, day", limit="50000",
                    where=f"transit_timestamp in({hours}) AND transit_mode = 'subway'{extra}")

    with ThreadPoolExecutor(5) as pool:
        return [row for rows in pool.map(chunk, range(0, len(days), 4)) for row in rows]


def ids():
    days = {}
    for row in melbourne("location_id, sensing_date, count(*) as n"):
        if int(row["n"]) >= 20:
            days[row["location_id"]] = days.get(row["location_id"], 0) + 1
    units = {"melbourne": pick("melbourne", days)}

    days = {}
    for row in mta(MTA_HOURS):
        if int(row["n"]) >= 20:
            days[row["station_complex_id"]] = days.get(row["station_complex_id"], 0) + 1
    units["mta_complexes"] = pick("mta_complexes", days)

    rows = soda(CTA, select="station_id, count(distinct date) as n",
                where=between("date", *PERIODS["cta_second"]), group="station_id", limit="5000")
    units["cta_second"] = pick("cta_second", {r["station_id"]: int(r["n"]) for r in rows}, UNITS)

    (HERE / "units.json").write_text(json.dumps(units, indent=1) + "\n")
    for name, chosen in units.items():
        print(f"{name}: {len(chosen)} units: {' '.join(chosen)}")


def values():
    units = json.loads((HERE / "units.json").read_text())
    out = HERE / "final"
    out.mkdir(exist_ok=True)
    panels = {}

    chosen = f" and location_id in ({','.join(units['melbourne'])})"
    rows = melbourne("location_id, sensing_date, count(*) as n, sum(pedestriancount) as total", chosen)
    panels["melbourne"] = {(f"melbourne_{r['location_id']}", r["sensing_date"][:10]): r["total"]
                           for r in rows if int(r["n"]) >= 20}

    chosen = " AND station_complex_id in(" + ",".join(f"'{u}'" for u in units["mta_complexes"]) + ")"
    rows = mta(MTA_HOURS + ", sum(ridership) as total", chosen)
    panels["mta_complexes"] = {(f"mta_{r['station_complex_id']}", r["day"][:10]): r["total"]
                               for r in rows if int(r["n"]) >= 20}

    where = between("date", *PERIODS["cta_second"])
    where += " AND station_id in(" + ",".join(f"'{u}'" for u in units["cta_second"]) + ")"
    rows = soda(CTA, select="station_id, date, rides", where=where, limit="100000")
    if len({(r["station_id"], r["date"][:10]) for r in rows}) != len(rows):
        raise RuntimeError("cta_second: a station has two rows for one day")
    panels["cta_second"] = {(f"cta_{r['station_id']}", r["date"][:10]): r["rides"] for r in rows}

    for name, cells in panels.items():
        days = {}
        for unit, _ in cells:
            days[unit.split("_")[-1]] = days.get(unit.split("_")[-1], 0) + 1
        ends = (min(day for _, day in cells), max(day for _, day in cells))
        if pick(name, days) != units[name] or ends != PERIODS[name]:
            raise RuntimeError(f"{name}: the source no longer covers the chosen places and dates")

    lines = []
    for name, cells in panels.items():
        path = out / f"{name}.csv"
        with open(path, "w", newline="") as file:
            writer = csv.writer(file, lineterminator="\n")
            writer.writerow(["series", "date", "value"])
            for (unit, day), value in sorted(cells.items()):
                writer.writerow([unit, day, f"{float(value):.10g}"])
        count = len({unit for unit, _ in cells})
        digest = hashlib.sha256(path.read_bytes()).hexdigest()
        lines.append(f"{digest}  {name}.csv  {count} units, {len(cells)} unit-days")
    (HERE / "final.sha256").write_text("\n".join(lines) + "\n")
    print("\n".join(lines))


if __name__ == "__main__":
    {"ids": ids, "values": values}[sys.argv[1]]()
