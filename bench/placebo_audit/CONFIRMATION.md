# Confirmation: guarding daily checks against unusual days

The [first audit](README.md) found that daily monitoring raised a false alarm in
11.0% of real windows, against a target of 5%. Most alarms fired in the first
week, many near holidays. `ExperimentPlanner` now limits how much any single day
can count for in the alarm score (`:day_limit`, two standard deviations by
default) and can leave out days named in advance (`:ignore`).

That fix was designed while looking at the first audit's data, so it has to be
judged on other data.

## Design

Everything in this section was fixed before any value in `confirm.csv` was
downloaded.

**Data.** 29 public daily series that the first audit did not analyse, over the
same three years: other Wikipedia languages, other npm packages, and other counts from
US cities and counties. Candidates were checked only for having a count on every
day. Four are parts of totals that the first audit did use (two Chicago crime
types and two New York request types), others come from the same publishers, and
all share the same calendar. So this is new data but not a fully independent
world.

A series that fails to download is retried from the same endpoint. One that stays
empty is dropped and named here, never replaced.

**Windows, model and settings** are those of the first audit's main arm.

| Arm | What it is |
|---|---|
| Unguarded | the old behaviour, `day_limit: nil` |
| **Guarded** | the new default |
| Guarded, holidays named | also ignores 24 December to 1 January, plus US federal holidays and the day after Thanksgiving for US series |
| Guarded, simulated | windows simulated from each fitted model, then fitted again |

Unguarded and guarded use the same fits and the same simulation seeds.

**The fix passes** if, for the guarded arm on real data:

1. the false alarm rate is at most **10%**, the limit the first audit used;
2. it is lower than the unguarded rate on the same windows; and
3. it detects a planted 10% lift at most **3 percentage points** less often than
   the unguarded arm.

The holiday arm is reported but does not decide anything.

## Result, 2026-12-26

**Pass, by one window.** The guard helps, but daily monitoring still does not keep
its 5% promise on real data. All 29 series downloaded complete.

| New data, 236 windows | False alarms | 95% interval | 10% lift detected |
|---|---|---|---|
| Unguarded | 12.7% | 9.5% to 15.9% | 31.8% |
| **Guarded** | **9.7%** | 6.5% to 13.0% | 30.1% |
| Guarded, holidays named | 8.5% | 5.6% to 11.5% | 32.6% |
| Guarded, simulated | 5.1% | 3.0% to 7.2% | 33.5% |

- The guarded arm raised 23 false alarms. 24 would have failed the 10% rule.
- The guard removed 11 false alarms and added 4. That split is suggestive but could
  still be chance (two-sided sign test, p = 0.12).
- On the data the fix was built on, false alarms fell from 11.0% to 5.8%. The
  smaller gain here is why the fix needed testing on other data.
- Naming holidays did not help consistently: 8.1% against 5.8% on the old data,
  8.5% against 9.7% on the new.
- A single check at day 28 raised a false alarm in 7.6% of windows here, against
  4.2% in the first audit.

These windows have now been used. The next change needs new data again.

## Data sources and terms

`confirm.csv` was downloaded on 2026-12-26. Wikimedia, npm, MTA, Chicago and
New York City sources are as listed in the [audit](README.md#data-sources-and-terms).
The others, with the licence each portal showed that day:

| Source | Publisher | Licence shown |
|---|---|---|
| [Crime incidents](https://data.buffalony.gov/d/d6g9-xbgu) | Buffalo Police Department | US government public domain |
| [Service requests](https://data.cambridgema.gov/d/2z9k-mv9g) | City of Cambridge, attributed to SeeClickFix | none stated |
| [311 requests](https://data.cincinnati-oh.gov/d/gcej-gmiw) | City of Cincinnati | public domain |
| [Crime](https://data.montgomerycountymd.gov/d/icn6-v9z3) | Montgomery County, MD | public domain |
| [Collisions](https://data.montgomerycountymd.gov/d/bhju-22kf) | Montgomery County, MD | public domain |
| [Traffic violations](https://data.montgomerycountymd.gov/d/4mse-ku6q) | Montgomery County, MD | none stated |
| [Service requests](https://data.norfolk.gov/d/nbyu-xjez) | Norfolk Cares Center | public domain |
| [Fire and emergency calls](https://data.sf.gov/d/nuek-vuh3) | City of San Francisco | PDDL |
