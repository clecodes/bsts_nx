# One final test of `BstsNx.PlaceStudy`

**Result: passed.** See [the results](../results/2026-12-26-place-study.md). Everything below
is as it was before the run.

Written and committed before any value of the final data was downloaded. It is run
once. Whatever comes out is reported, and nothing is tuned afterwards.

## The two promises

For places that get a change, compared with similar places that do not:

1. **The 95% range is right about 95% of the time.**
2. **An effect of the size `plan/2` calls detectable is detected about 80% of the
   time**, meaning the whole 95% range is on its side of zero.

Both are checked where nothing was changed, so any effect found is an error. For
the second, an effect of exactly the promised size is added to the error.

## The method being tested

`lib/bsts_nx/place_study.ex` as committed with this file. Its module documentation
describes it. The settings are fixed: 182 days to fit the weights, 91 days for the
weekday levels, at least 455 days of history, and unchanged groups counted as four
past periods.

## Development data

Three panels, seen many times while the method was built: Chicago 'L' stations
(first 20), New York bicycle counters and Building Data Genome 2 electricity meters.
The method was chosen on them, so these figures flatter it.

| Panel | Right (target 95%) | Detected (target 80%) | Judgements |
|---|---|---|---|
| All | 97.5% | 86.0% | 8,894 |
| Chicago stations | 99.4% | 89.8% | 3,960 |
| New York bicycles | 96.9% | 84.4% | 3,435 |
| Buildings | 93.9% | 79.3% | 1,499 |

Another 250 judgements had no answer. Judgements overlap in time and share places,
so they are far from independent.

An earlier version took the uncertainty from eight past blocks of the changed places
only. Where it promised that 10% or less was detectable, its ranges were right 84-88%
of the time and it detected 70-78%. Promises look small partly when the past happened
to be calm. That is why every past week is now used and the unchanged groups are
blended in, and why there is a separate rule below for small promises.

## Final data

Named in `bench/verdict/comparison/fetch.py` before any value was seen. `fetch.py`
picks 20 places from each by id and by the number of days present; the ids are in
`units.json`.

| Panel | What | Dates | Limits |
|---|---|---|---|
| `melbourne` | Pedestrian counters | 2024-12-28 to 2026-12-25 | Two years only, so few start dates and little on 8 weeks |
| `mta_complexes` | New York subway station complexes | 2022 to 2024 | Includes recovery from the pandemic |
| `cta_second` | Chicago 'L' stations ranked 21 to 40 | 2023 to 2025 | Same system and dates as development data, so not independent |

So far only column names, record counts and the number of days with data have been
read. All three panels count people moving about cities. A pass says little about
sales, web traffic or anything else.

## The run

`run.exs` on each panel: groups of 1 (every place), 3 and 5 (20 random groups each,
fixed seed), judged at day 455 and every 28 days after, over 2, 4 and 8 weeks.

    python3 -I bench/place_study/fetch.py values
    MIX_ENV=test mix run bench/place_study/run.exs OUT.csv bench/place_study/final/PANEL.csv
    # the first line of one OUT.csv, then the rows of all three
    python3 -I bench/place_study/report.py ALL.csv --final

## Pass rules

All must hold (`check_rules` in `report.py`):

| | Right | Detected |
|---|---|---|
| Mean of Melbourne and New York | 93-100% | 76-93% |
| Each of the three panels | at least 89% | at least 70% |
| Melbourne and New York together, where 20% or less was promised | at least 90% | at least 72% |

The last row needs at least 200 judgements; with fewer, the test fails. In each panel,
at least 85% of the plans must also get an estimate afterwards, so that windows cannot
drop out unnoticed.

Simulated 40 times on made-up panels of the same shape (`report.py --rules`), a correct
method passes 40 times. One that understates its standard deviation 1.25 times passes
once, and one that understates it 1.5 times or overstates it twice never passes.

- **Pass:** the module can be offered in a release, with the measured figures in its
  documentation.
- **Fail:** the module is not released, and the result is recorded next to this file.

A problem with the data itself, such as a source that no longer covers the dates, is
reported and is neither a pass nor a fail.
