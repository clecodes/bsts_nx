#!/usr/bin/env python3
"""Downloads the series for the one final run of the verdict validation.

NOT YET RUN. Run it only after the rules, settings and series list are
committed, and run the study once. Both steps go to public APIs without keys.

    python3 bench/verdict/fetch.py ids      # writes datasets.json; commit it
    python3 bench/verdict/fetch.py counts   # writes final.csv

`ids` looks each city dataset up by its exact title in the portal's catalog and
reads the catalog only. It takes the date column named below if the catalog
lists it as a date; the names below were written from memory and are NOT
verified. Where one is wrong, the step lists the date columns and stops: pick
one, edit this file, commit, and run `ids` again, all before `counts`.

A series that cannot be downloaded, or has under 95% of days, is named and
dropped by `counts`, never replaced.
"""

import json
import sys
import urllib.parse
from concurrent.futures import ThreadPoolExecutor
from datetime import date, timedelta
from pathlib import Path
import csv

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent / "placebo_audit"))
import fetch as audit  # noqa: E402

# Ends eight weeks before the download so that late reports have arrived.
START, END = date(2023, 1, 1), date(2026, 10, 31)
audit.START, audit.END, audit.AFTER = START, END, END + timedelta(days=1)

WIKIPEDIAS = "en vi no el ro th bg ca sr hi bn ms hr sk lt sl".split()
PROJECTS = ["en.wiktionary", "en.wikivoyage", "en.wikisource", "en.wikiquote",
            "commons.wikimedia"]
PACKAGES = "debug uuid rxjs prettier mocha yargs dotenv semver glob ws minimist cors".split()

# name: (portal, exact title, expected date column)
CITY = {
    "chicago_traffic_crashes": (audit.CHICAGO, "Traffic Crashes - Crashes", "crash_date"),
    "chicago_building_violations": (audit.CHICAGO, "Building Violations", "violation_date"),
    "nyc_ems": (audit.NYC, "EMS Incident Dispatch Data", "incident_datetime"),
    "nyc_fire": (audit.NYC, "Fire Incident Dispatch Data", "incident_datetime"),
    "nyc_arrests": (audit.NYC, "NYPD Arrest Data (Historic)", "arrest_date"),
    "seattle_police": ("data.seattle.gov", "SPD Crime Data", "report_date_time"),
    "dallas_police": ("www.dallasopendata.com", "Police Incidents", "date1"),
}


def project(name):
    url = (
        "https://wikimedia.org/api/rest_v1/metrics/pageviews/aggregate/"
        f"{name}/all-access/user/daily/{START:%Y%m%d}00/{END:%Y%m%d}00"
    )
    return {
        f"{i['timestamp'][:4]}-{i['timestamp'][4:6]}-{i['timestamp'][6:8]}": i["views"]
        for i in audit.get(url)["items"]
    }


def npm(package):
    # At most 18 months per request, and one request at a time.
    values = {}
    with audit.NPM_TURN:
        first = START
        while first <= END:
            last = min(first + timedelta(days=500), END)
            audit.time.sleep(2)
            url = f"https://api.npmjs.org/downloads/range/{first}:{last}/{package}"
            values |= {d["day"]: d["downloads"] for d in audit.get(url)["downloads"]}
            first = last + timedelta(days=1)
    return values


def ids():
    found, problems = {}, []
    for name, (portal, title, column) in CITY.items():
        query = urllib.parse.urlencode(
            {"domains": portal, "search_context": portal, "only": "dataset",
             "q": title, "limit": "50"})
        results = audit.get(f"https://api.us.socrata.com/api/catalog/v1?{query}")["results"]
        matches = [r["resource"] for r in results if r["resource"]["name"] == title]
        if len(matches) != 1:
            problems.append(f"{name}: {len(matches)} datasets titled {title!r} (dropped)")
            continue
        resource = matches[0]
        dates = [field for field, kind in
                 zip(resource["columns_field_name"], resource["columns_datatype"])
                 if "date" in kind.lower()]
        if column not in dates:
            problems.append(f"{name}: no date column {column!r}; it has {dates}")
            continue
        found[name] = {"portal": portal, "dataset": resource["id"], "column": column}
    (HERE / "datasets.json").write_text(json.dumps(found, indent=2) + "\n")
    print("\n".join(problems) or f"all {len(found)} datasets found")
    sys.exit(bool(problems))


def counts():
    datasets = json.loads((HERE / "datasets.json").read_text())
    wanted = {
        **{f"wikipedia_{code}": (audit.wikipedia, code) for code in WIKIPEDIAS},
        **{name: (project, name) for name in PROJECTS},
        **{f"npm_{name}": (npm, name) for name in PACKAGES},
        "mta_sir": (audit.mta, "SIR"),
        **{name: (audit.socrata, d["portal"], d["dataset"], d["column"])
           for name, d in datasets.items()},
    }
    with ThreadPoolExecutor(8) as pool:
        results = list(pool.map(audit.download, wanted.items()))

    days = (END - START).days + 1
    kept = []
    for name, values, error in results:
        enough = not error and len(values) >= 0.95 * days
        print(f"{name:28} {len(values):5}/{days} days  {error or ''}{'' if enough else '  DROPPED'}")
        if enough:
            kept.append((name, values))

    with open(HERE / "final.csv", "w", newline="") as file:
        writer = csv.writer(file, lineterminator="\n")
        writer.writerow(["series", "date", "value"])
        for name, values in kept:
            for day in sorted(values):
                writer.writerow([name, day, f"{values[day]:.0f}"])
    print(f"{len(kept)} series kept; under 30 means the run does not count")


if __name__ == "__main__":
    {"ids": ids, "counts": counts}[sys.argv[1]]()
