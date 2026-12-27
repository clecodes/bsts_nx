# Do comparison series make a one-shot verdict usable?

**No, not at a smallest effect of 10%. Do not design it on this basis.**

The go rule was committed before the panels were downloaded (610bb7a; the
scripts came from an interrupted attempt, which left no panel files that could
be found): one simple method must, in at least two panels of similar units, make at least 25% of 28-day windows
answerable at 10% with at least 90% coverage. No method does so in any panel.

Comparisons do help a lot, mostly at 20%. The three new panels hold 54 units
and 928 windows.

## The panels

| Panel | Units | Days | Windows | Source and licence |
|---|---|---|---|---|
| cta | 20 rail stations | 2023-2025 | 440 | data.cityofchicago.org `5neh-572f`, City of Chicago terms of use |
| nyc_bikes | 14 bicycle counters | 2023-2025 | 308 | data.cityofnewyork.us `uczf-rk3c`, `smn3-rzf9`, no licence stated |
| bdg2 | 20 Education buildings at one site, electricity | 2016-2017 | 180 | Building Data Genome Project 2, CC BY-SA 4.0 |

Units were picked by ids, names and days present, never by values. The exact
rules are at the top of `fetch.py`. The panels are not kept in the repository.

- Only 14 bicycle counters met the rule.
- bdg2 is 2.0 years, short of the 2.5 wanted, so it has only 9 start dates, all
  April to December 2017. Its source file is 175 MB.
- Some units look poor: `bike_100009425` has 229 zero days (treated as
  missing), two counters have daily medians of 15 and 22, and three buildings
  have medians of 4 to 12 kWh. They were kept, since dropping them after seeing
  results would be tuning. The stations have nothing missing and still fail.

Families inside `bench/placebo_audit/series.csv` (wikipedia, npm, mta) were run
too. They do not count, having been examined before. They would not pass if
counted: they reach the 25% share but not the coverage. Weighted, at 10%:
wikipedia (10 series) 33.2% answerable, 87.7% covered; npm (8) 44.3%, 87.2%;
mta (5) 29.1%, 84.4%.

## Method

Each unit takes a turn as treated; the others are its comparisons. Nothing was
changed, so the true effect is taken as zero. Everything is in logs. Estimates
and their uncertainty use only days before the window: `s` is the root mean
square error at the 8 earlier 28-day blocks, and the 95% range is
`estimate -/+ 2.306 s`. An effect `m` is answerable when
`3.148 s <= log(1 + m)` (80% power). So 10% needs `s` of at most 3.0%, and 20%
at most 5.8%.

- **none**: no comparisons.
- **equal**: log ratio to the equal-weight mean of the comparisons.
- **weighted**: comparison weights (not negative, summing to 1) fitted on the
  182 days before the window.
- **drift**: weekday effects plus a straight line fitted to those 182 days.

Without drift, each weekday is still set against its mean over the last 91 days.

## Results, all comparisons

Cells are: share of windows answerable (coverage among them). "s" is the median.

At 10%, which decides:

| Method | cta | nyc_bikes | bdg2 | pooled |
|---|---|---|---|---|
| none | 0.0% (-) | 0.0% (-) | 2.2% (50%) | 0.4% (50%) |
| equal | 5.7% (80.0%) | 0.0% (-) | 1.7% (100%) | 3.0% (82.1%) |
| weighted | 18.6% (87.8%) | 6.5% (65.0%) | 6.1% (90.9%) | 12.2% (84.1%) |
| equal, drift | 1.1% (100%) | 0.0% (-) | 0.0% (-) | 0.5% (100%) |
| weighted, drift | 19.3% (88.2%) | 9.1% (75.0%) | 6.7% (91.7%) | 13.5% (85.6%) |
| s, weighted | 4.0% | 8.3% | 8.5% | 5.6% |

At 20%, a readout only:

| Method | cta | nyc_bikes | bdg2 | pooled |
|---|---|---|---|---|
| none | 1.8% (37.5%) | 0.6% (50%) | 32.2% (87.5%) | 7.3% (80.3%) |
| equal | 40.9% (88.3%) | 2.3% (85.7%) | 30.0% (88.7%) | 26.0% (88.3%) |
| weighted | 71.4% (94.6%) | 29.9% (85.6%) | 30.0% (90.4%) | 49.6% (92.3%) |
| equal, drift | 26.6% (95.7%) | 2.3% (71.4%) | 25.0% (86.7%) | 18.2% (92.3%) |
| weighted, drift | 71.1% (95.2%) | 28.9% (89.7%) | 28.9% (90.2%) | 48.9% (93.6%) |

The script names "weighted, drift" as best, but only by the tie-break (all pass
no panel). Plain weighted is the one to prefer: it answers about as often with
all comparisons, more often with few, and its actual error is smaller (pooled
rms 11.5% against 13.5%).

95% intervals for the answerable share at 10%, weighted with drift: cta 9-32%,
nyc_bikes 2-20%, bdg2 0-17%. Coverage intervals are very wide (cta 73-98%).
They resample units and start dates and say nothing about other cities or sites.

## Fewer comparisons

Weighted method, random draws of comparisons. Cells as above.

| Comparisons | cta | nyc_bikes | bdg2 | pooled |
|---|---|---|---|---|
| **10%** | | | | |
| all (13 or 19) | 18.6% (87.8%) | 6.5% (65.0%) | 6.1% (90.9%) | 12.2% (84.1%) |
| 5 | 12.0% (85.7%) | 3.1% (72.9%) | 1.1% (60.0%) | 7.0% (83.0%) |
| 3 | 11.7% (83.7%) | 1.0% (53.8%) | 3.3% (66.7%) | 6.5% (80.7%) |
| 1 | 4.0% (75.0%) | 0.2% (2 of 3) | 0.7% (1 of 6) | 2.1% (71.1%) |
| **20%** | | | | |
| all | 71.4% (94.6%) | 29.9% (85.6%) | 30.0% (90.4%) | 49.6% (92.3%) |
| 5 | 59.6% (92.8%) | 15.6% (87.4%) | 20.4% (87.8%) | 37.4% (91.6%) |
| 3 | 51.3% (91.6%) | 7.6% (81.7%) | 22.1% (82.1%) | 31.1% (89.5%) |
| 1 | 30.6% (90.8%) | 0.6% (88.9%) | 10.0% (79.8%) | 16.6% (89.6%) |

## Several places changed at once

**Still no.** The same go rule was applied to 5 places changed together, with the
rest of the panel as comparisons (`several.py`, committed as 0326f62 before it
was run on these panels). Only cta passes; two panels were needed.

Weighted method. Cells as above.

| Places changed | cta | nyc_bikes | bdg2 | pooled |
|---|---|---|---|---|
| **10%** | | | | |
| 1 | 18.6% (87.8%) | 6.5% (65.0%) | 6.1% (90.9%) | 12.2% (84.1%) |
| 3 | 46.8% (90.8%) | 4.3% (84.2%) | 2.2% (3 of 3) | 21.6% (90.4%) |
| **5, decides** | 52.7% (94.0%) | 1.8% (6 of 8) | 2.8% (5 of 5) | 23.1% (93.5%) |
| 8 | 58.2% (96.5%) | 4.8% (71.4%) | 10.6% (93.8%) | 27.9% (94.5%) |
| **20%** | | | | |
| 1 | 71.4% (94.6%) | 29.9% (85.6%) | 30.0% (90.4%) | 49.6% (92.3%) |
| 5 | 85.0% (94.4%) | 19.8% (77.6%) | 33.9% (94.9%) | 49.2% (91.7%) |
| 8 | 87.0% (96.9%) | 32.5% (87.4%) | 51.7% (96.6%) | 58.4% (94.7%) |

- Averaging 5 places does cut the noise to about half of one place (0.47 to
  0.52; 0.45 if the places were unrelated). But a group averages quiet and noisy
  places, so it can end up noisier than its quietest member. In the bicycle and
  building panels that left too much noise for 10%.
- **Over all windows, answerable or not, the 95% range held 95.1% of the time**
  with 5 places (cta 95.2%, nyc_bikes 93.8%, bdg2 98.2%). The range is about
  right; it is keeping only the calm windows that costs coverage.
- Groups overlap, the panels had been examined before, and more changed places
  leaves fewer comparisons (6 of 14 bicycle counters at 8), so read the
  differences between rows loosely.

Full output: `bench/results/2026-12-26-verdict-several-places.md`.

## What a next design would need to know

- **Choosing calm windows costs coverage.** On a synthetic panel where
  comparisons work well (`measure.py --check`), coverage is about 95% over all
  windows but 92% among those answerable at 10% (87-88% with drift). `s` comes
  from 8 blocks, and the windows where it happens to be small are overconfident.
  The real panels, at 84-88% there, have the same problem and somewhat more.
- At 10% very few ranges land wholly beyond 10% with no change, so the failure
  is mainly that the question cannot be answered.
- These "true effects" are zero only as far as we know. Real local events count
  as error, as they would for an operator.

## Reproduce

```bash
python3 -I bench/verdict/comparison/fetch.py TMPDIR
python3 -I bench/verdict/comparison/measure.py --check
python3 -I bench/verdict/comparison/measure.py TMPDIR   # about 2 minutes, needs numpy
python3 -I bench/verdict/comparison/several.py TMPDIR 5 # places changed together
```

The full output is in `bench/results/2026-12-26-verdict-comparison.md`. The
downloads behind it had these sha256 prefixes; live city feeds may change.

| File | sha256 |
|---|---|
| cta.csv | `dbaab597796d9ea3` |
| nyc_bikes.csv | `7a9ebf4b65fc41b5` |
| bdg2.csv | `7109bd0d90d34041` |

One change after the protocol commit (610bb7a): the first bdg2 download failed
because its metadata is stored in Git LFS. The address was fixed and `fetch.py`
now takes panel names (3b88cce). No rule changed.

The panels reserved for a final test are named at the top of `fetch.py` and were
not downloaded. `confirm.csv` was not used.
