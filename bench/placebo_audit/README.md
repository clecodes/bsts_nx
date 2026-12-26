# Placebo audit

Does `BstsNx.ExperimentPlanner` keep its promised false alarm rate on real data?

`peeking/3` finds a threshold that should let you check a running intervention
every day for four weeks and still raise a false alarm only 5% of the time. It
finds that threshold by simulating from the model. This audit applies it to real
daily series on dates when we intervened in nothing, and counts the alarms.

## Design

Everything in this section was fixed before any real monitored period was
analysed. Trial runs fitted models to a few real histories, but only to simulate
windows from them.

**Data.** 38 public daily series, 2023-01-01 to 2025-12-31: Wikipedia page views
by language, npm downloads, New York and Chicago transit, and crime, collision,
service-request, fire-call and bicycle counts from US cities. `fetch.py` lists
them, and `series.csv` is the snapshot used. All were chosen by source, before
any was analysed.

**Windows.** Each series is cut into back-to-back 118-day windows: 90 days of history, then 28 days that are checked daily. Windows with a
missing or zero day are dropped. No window is dropped for looking unusual.
Each series starts at an offset computed from its name, so that the series are
not all tested on the same few dates.

"Nothing happened" means that we did nothing. Holidays, outages, storms and
policy changes all fall inside these windows. A real user faces them too.

**Analysis.** Values are analysed as logs, without control series. For each
window: `calibrate/3` on the history, `peeking/3` with daily looks and a 5%
target, then `monitor/4`, all with their default settings.

| Arm | Model | World |
|---|---|---|
| Main | `careful`: drifting level, weekly pattern, weak priors scaled to the data | real |
| Reference | `careful` | simulated from the model fitted to each real window, then fitted again |
| Defaults | `defaults`: what the library builds from `seasonality: 7` alone | real |

The defaults arm uses priors with a fixed scale of 1 on data rescaled to unit
variance. In trial runs they dominated 90 days of data. It shows what happens
with default priors on rescaled data, not on raw values.

The reference arm separates two causes. Alarms above 5% there come from
estimating the variances on 90 days. Any further excess in the main arm comes
from real data not behaving like the model.

**Stopping rules**, applied to the main arm. The simulation-backed claims fail if:

- the false alarm rate with daily checks and the adjusted threshold is above
  **10%**, or
- the median over series of `z_rms` is above **1.3**. `z_rms` is the root mean
  square of the four-week effect divided by its reported standard deviation. It
  should be near 1.

**Also reported:** how often a planted 10% lift is detected, because a method
that never raises an alarm would pass both rules and be useless.

**Known limits.** Windows overlap in calendar time across series, and some series
are related, so the evidence is weaker than the window count suggests. The
interval resamples whole series to allow for the first kind of dependence within
a series, but not for events that hit many series at once.

## Run it

```bash
python3 bench/placebo_audit/fetch.py   # optional: refreshes series.csv
bash bench/placebo_audit/run.sh audit  # writes bench/results/<date>-placebo-audit.jsonl
mix run bench/placebo_audit/report.exs bench/results/<file>.jsonl
```

The sources revise their history, so a fresh download will not match the
snapshot exactly.

## Result, 2026-12-26

**Fail, narrowly.** With daily checks and the adjusted threshold, 34 of 309 real
windows raised a false alarm: 11.0%, against a limit of 10% and a target of 5%.
The 95% interval is 7.4% to 14.8%, so the true rate is probably above 5% but could
be on either side of 10%. `z_rms` passed at 0.72.

| | Main (real) | Reference (simulated) | Default priors (real) |
|---|---|---|---|
| Daily checks, adjusted threshold | 11.0% | 3.6% | 0.6% |
| Daily checks, usual threshold | 22.3% | 12.9% | 1.6% |
| One check at day 28 | 4.2% | 3.2% | 0.0% |
| Median `z_rms` | 0.72 | 0.88 | 0.16 |
| Planted 10% lift detected | 37.9% | 38.2% | 1.6% |

- The code does what it promises in its own world (3.6%). The excess comes from
  real data not behaving like the model.
- A single check on day 28 held its 5% target.
- Default priors on rescaled data are safe only because they almost never detect
  anything.

### Exploratory

Found after seeing the results (`explore.exs`), so these are leads, not findings.

- 29 of the 34 alarms fired in the first week, 9 of them on day 1.
- Windows that include 20-31 December raised alarms in 12 of 24 cases, against 22
  of 285 elsewhere (7.7%). Several other alarms fall on or next to US holidays.
- That fits one unusual day tripping an early check, which a Gaussian model without
  holidays does not expect.

A fix has to be judged on data this audit has not used. See
[CONFIRMATION.md](CONFIRMATION.md) for the first one.

**Snapshot note.** npm limited the request rate during the first download, so
`npm_express` was fetched separately from the same endpoint and added to
`series.csv` before the audit ran.

## Data sources and terms

`series.csv` holds daily totals computed from these sources, downloaded
2026-12-26. Licences are as shown by each portal on that date.

| Source | Publisher | Licence shown |
|---|---|---|
| [Pageviews API](https://wikimedia.org/api/rest_v1/) | Wikimedia Foundation | not checked |
| [Download counts API](https://api.npmjs.org/) | npm | not checked |
| [MTA ridership](https://data.ny.gov/d/sayj-mze2) | Metropolitan Transportation Authority | none stated |
| [CTA ridership](https://data.cityofchicago.org/d/6iiy-9s97) | Chicago Transit Authority | portal terms of use |
| [Crimes](https://data.cityofchicago.org/d/ijzp-q8t2) | Chicago Police Department | portal terms of use |
| [311 requests](https://data.cityofchicago.org/d/v6vf-nfxy) | City of Chicago | portal terms of use |
| [311 requests](https://data.cityofnewyork.us/d/erm2-nwe9) | NYC 311 | none stated |
| [Collisions](https://data.cityofnewyork.us/d/h9gi-nx95) | New York Police Department | none stated |
| [311 cases](https://data.sf.gov/d/vw6y-z8j6) | San Francisco 311 | PDDL |
| [Police incidents](https://data.sf.gov/d/wg3w-h783) | San Francisco Police Department | PDDL |
| [Fremont Bridge counter](https://data.seattle.gov/d/65db-xm6k) | City of Seattle | public domain |
| [Fire 911 calls](https://data.seattle.gov/d/kzjm-xkqj) | City of Seattle | public domain |
| [311 requests](https://data.austintexas.gov/d/xwdj-i9he) | City of Austin | public domain |
