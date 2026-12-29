# One final test of regular closing days in `BstsNx.PlaceStudy`

**Result: passed.** See [the results](../../results/2026-12-28-place-study-closing-days.md).
Everything below is as it was before the run.

Written before any value of the final data was downloaded. It is run once. Whatever comes
out is reported, and nothing is tuned afterwards.

## What changed in the method

`PlaceStudy` needed 90% of all days, so a place closed one day a week (86%) got no answer.
Now a weekday on which a place has data at most 6 times in the 26 fitting weeks counts as a
closing day and is left out for that place, for up to two weekdays. Every threshold is the
same share of the remaining days. The settings of the first test are otherwise unchanged.

When every place is open all week, nothing changes. On the six panels of the first study, all 42,769
errors that had a value were identical to the last digit, and none appeared or disappeared.
The first test and [its protocol](../PROTOCOL.md) therefore still stand.

## The two promises

The same as in the first test, now for places with closing days: the 95% range is right about
95% of the time, and an effect of the size `plan/2` calls detectable is detected about 80% of
the time.

## Development data

The three development panels of the first study with closing days cut out of them. These
figures were seen before this protocol was written.

| Panel | Right (target 95%) | Detected (target 80%) | Judgements |
|---|---|---|---|
| All | 97.3% | 86.4% | 8,744 |
| Chicago stations, no Sundays | 99.0% | 90.2% | 3,960 |
| New York bicycles, no weekends | 97.2% | 85.3% | 3,288 |
| Buildings, half of them without Sundays | 92.9% | 78.8% | 1,496 |

## Final data

Places that really close. `fetch.py` picks 20 from each by id and by which days have data; the
ids are in `units.json`.

| Panel | What | Closed | Dates |
|---|---|---|---|
| `cta_bus` | Rides on Chicago bus routes | Saturdays and Sundays | 2023 to 2025 |
| `austin_parking` | Money paid for street parking in Austin, by phone or web, by zone | Sundays | July 2022 to June 2025 |

So far only ids, day counts and column names have been read. In both panels all places close on
the same days. Panels where some places close and others do not are covered by unit tests and
the third development panel only. Neither panel is shop sales. Chicago buses share a city and
dates with stations used before, so they are not fully independent of the earlier data. Places
are picked partly for having data up to the end, as in the first test, so this says nothing
about places that stop reporting.

## The run

`../run.exs`, unchanged: groups of 1, 3 and 5 places, judged at day 455 and every 28 days
after, over 2, 4 and 8 weeks.

    python3 -I bench/place_study/closing_days/fetch.py values
    MIX_ENV=test mix run bench/place_study/run.exs OUT.csv bench/place_study/closing_days/final/PANEL.csv
    python3 -I bench/place_study/closing_days/report.py OUT_BUS.csv OUT_PARKING.csv

## Pass rules

All must hold (`check_rules` in `report.py`). The limits are those of the first test.

| | Right | Detected |
|---|---|---|
| Mean of the two panels | 93-100% | 76-93% |
| Each panel | at least 89% | at least 70% |
| Both together, where 30% or less was promised | at least 90% | at least 72% |

The last row needs at least 200 judgements. It was 20% in the first test; it is higher here
because parking zones and single bus routes are smaller than subway stations. Each panel must
have at least 1,500 judgements and at least 300 for each study length. At least 85% of its
plans must also get an estimate afterwards. Rises and falls must each be detected at least 65%
of the time in each panel, so that one cannot hide the other.

Simulated 20 times on made-up panels (`report.py --rules`), a correct method
passes 20 times. One that understates its standard deviation 1.25 or 1.5 times never passes,
and one that overstates it twice passes once. The simulation has no closing days in it: it
shows what the limits can tell apart, not that closing days work.

- **Pass:** closing days can be offered in a release and on the site, with these figures.
- **Fail:** the site says that places with closing days are not supported and gives them no
  answer, and the change to the library is not released.

A problem with the data itself is reported and is neither a pass nor a fail.
