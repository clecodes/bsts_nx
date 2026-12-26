#!/usr/bin/env python3
"""Downloads the public daily series for the placebo audit.

    python3 bench/placebo_audit/fetch.py            # the audit: series.csv
    python3 bench/placebo_audit/fetch.py confirm    # the confirmation: confirm.csv

Writes the file next to this one, one row per series and day. The series were listed before any of them was analysed. Missing days are left out here and
handled by the audit. Needs no API keys. Series that fail to download are
reported and the exit status is 1, so a partial file is never mistaken for a
complete one.
"""

import csv
import json
import subprocess
import sys
import threading
import time
import urllib.parse
from concurrent.futures import ThreadPoolExecutor
from datetime import date, timedelta
from pathlib import Path

START, END = date(2023, 1, 1), date(2025, 12, 31)
AFTER = END + timedelta(days=1)


def get(url):
    # curl rather than urllib: it finds the system certificates, and its retries
    # honour the wait that npm asks for when it limits the request rate.
    command = ["curl", "-sSf", "-A", "time-series-benchmark/0.1",
               "--max-time", "45", "--retry", "4", url]
    done = subprocess.run(command, capture_output=True, text=True)
    if done.returncode != 0:
        raise RuntimeError(done.stderr.strip().splitlines()[-1])
    return json.loads(done.stdout)


def wikipedia(language):
    url = (
        "https://wikimedia.org/api/rest_v1/metrics/pageviews/aggregate/"
        f"{language}.wikipedia/all-access/user/daily/{START:%Y%m%d}00/{END:%Y%m%d}00"
    )
    return {
        f"{i['timestamp'][:4]}-{i['timestamp'][4:6]}-{i['timestamp'][6:8]}": i["views"]
        for i in get(url)["items"]
    }


NPM_TURN = threading.Lock()


def npm(package):
    # At most 18 months per request, and one request at a time.
    values = {}
    with NPM_TURN:
        for period in ["2023-01-01:2024-06-30", "2024-07-01:2025-12-31"]:
            time.sleep(2)
            url = f"https://api.npmjs.org/downloads/range/{period}/{package}"
            values |= {d["day"]: d["downloads"] for d in get(url)["downloads"]}
    return values


def socrata(host, dataset, day, value="count(*)", where=None):
    """Daily totals from a city or state open-data portal."""
    conditions = [f"{day} >= '{START}T00:00:00'", f"{day} < '{AFTER}T00:00:00'"]
    query = {
        "$select": f"date_trunc_ymd({day}) as d, {value} as n",
        "$where": " and ".join(conditions + ([where] if where else [])),
        "$group": "d",
        "$order": "d",
        "$limit": "5000",
    }
    url = f"https://{host}/resource/{dataset}.json?{urllib.parse.urlencode(query)}"
    return {row["d"][:10]: float(row["n"]) for row in get(url) if row.get("n")}


def mta(mode):
    return socrata("data.ny.gov", "sayj-mze2", "date", "sum(count)", f"mode = '{mode}'")


CHICAGO, NYC = "data.cityofchicago.org", "data.cityofnewyork.us"

SERIES = {
    **{f"wikipedia_{code}": (wikipedia, code)
       for code in ["de", "fr", "es", "ja", "it", "pt", "pl", "nl", "sv", "ru"]},
    **{f"npm_{name}": (npm, name)
       for name in ["express", "react", "lodash", "typescript",
                    "webpack", "axios", "moment", "chalk"]},
    "mta_subway": (mta, "Subway"),
    "mta_bus": (mta, "Bus"),
    "mta_lirr": (mta, "LIRR"),
    "mta_metro_north": (mta, "MNR"),
    "mta_bridges_tunnels": (mta, "BT"),
    "cta_bus": (socrata, CHICAGO, "6iiy-9s97", "service_date", "sum(bus)"),
    "cta_rail": (socrata, CHICAGO, "6iiy-9s97", "service_date", "sum(rail_boardings)"),
    "chicago_crimes": (socrata, CHICAGO, "ijzp-q8t2", "date"),
    "chicago_thefts": (socrata, CHICAGO, "ijzp-q8t2", "date", "count(*)", "primary_type = 'THEFT'"),
    "chicago_batteries": (socrata, CHICAGO, "ijzp-q8t2", "date", "count(*)", "primary_type = 'BATTERY'"),
    "chicago_311": (socrata, CHICAGO, "v6vf-nfxy", "created_date"),
    "nyc_311": (socrata, NYC, "erm2-nwe9", "created_date"),
    "nyc_311_parking": (socrata, NYC, "erm2-nwe9", "created_date", "count(*)", "complaint_type = 'Illegal Parking'"),
    "nyc_311_noise": (socrata, NYC, "erm2-nwe9", "created_date", "count(*)", "complaint_type = 'Noise - Residential'"),
    "nyc_collisions": (socrata, NYC, "h9gi-nx95", "crash_date"),
    "sf_311": (socrata, "data.sf.gov", "vw6y-z8j6", "requested_datetime"),
    "sf_police": (socrata, "data.sf.gov", "wg3w-h783", "incident_date"),
    "seattle_fremont_bikes": (socrata, "data.seattle.gov", "65db-xm6k", "date", "sum(fremont_bridge)"),
    "seattle_fire_911": (socrata, "data.seattle.gov", "kzjm-xkqj", "datetime"),
    "austin_311": (socrata, "data.austintexas.gov", "xwdj-i9he", "sr_created_date"),
}


# Chosen before any of these values was downloaded. Candidates were checked only
# for having a count on every day.
MONTGOMERY = "data.montgomerycountymd.gov"
CONFIRM = {
    **{f"wikipedia_{code}": (wikipedia, code)
       for code in ["ar", "cs", "da", "fa", "fi", "he", "hu", "id", "ko", "tr", "uk", "zh"]},
    **{f"npm_{name}": (npm, name) for name in ["commander", "eslint", "jest", "vue"]},
    "mta_access_a_ride": (mta, "AAR"),
    "chicago_assaults": (socrata, CHICAGO, "ijzp-q8t2", "date", "count(*)", "primary_type = 'ASSAULT'"),
    "chicago_vehicle_thefts": (socrata, CHICAGO, "ijzp-q8t2", "date", "count(*)", "primary_type = 'MOTOR VEHICLE THEFT'"),
    "nyc_311_street_condition": (socrata, NYC, "erm2-nwe9", "created_date", "count(*)", "complaint_type = 'Street Condition'"),
    "nyc_311_blocked_driveway": (socrata, NYC, "erm2-nwe9", "created_date", "count(*)", "complaint_type = 'Blocked Driveway'"),
    "sf_fire_calls": (socrata, "data.sf.gov", "nuek-vuh3", "call_date"),
    "buffalo_crimes": (socrata, "data.buffalony.gov", "d6g9-xbgu", "incident_datetime"),
    "cambridge_requests": (socrata, "data.cambridgema.gov", "2z9k-mv9g", "ticket_created_date_time"),
    "cincinnati_requests": (socrata, "data.cincinnati-oh.gov", "gcej-gmiw", "date_created"),
    "montgomery_crimes": (socrata, MONTGOMERY, "icn6-v9z3", "date"),
    "montgomery_collisions": (socrata, MONTGOMERY, "bhju-22kf", "crash_date_time"),
    "montgomery_traffic_stops": (socrata, MONTGOMERY, "4mse-ku6q", "date_of_stop"),
    "norfolk_requests": (socrata, "data.norfolk.gov", "nbyu-xjez", "creation_date"),
}


def download(job):
    name, (function, *arguments) = job
    try:
        values = function(*arguments)
        in_range = {d: v for d, v in values.items() if str(START) <= d <= str(END)}
        return name, in_range, None if in_range else "no rows"
    except Exception as error:
        return name, {}, repr(error)


def main():
    confirm = sys.argv[1:] == ["confirm"]
    wanted, output = (CONFIRM, "confirm.csv") if confirm else (SERIES, "series.csv")
    with ThreadPoolExecutor(8) as pool:
        results = list(pool.map(download, wanted.items()))

    with open(Path(__file__).with_name(output), "w", newline="") as file:
        writer = csv.writer(file, lineterminator="\n")
        writer.writerow(["series", "date", "value"])
        for name, values, _ in results:
            for day in sorted(values):
                writer.writerow([name, day, f"{values[day]:.0f}"])

    days = (AFTER - START).days
    for name, values, error in results:
        print(f"{name:24} {len(values):5}/{days} days  {error or ''}")
    sys.exit(any(error for _, _, error in results))


if __name__ == "__main__":
    main()
