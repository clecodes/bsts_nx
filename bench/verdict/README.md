# Can one analysis give a yes/no verdict on a change?

**Mostly not, at a smallest effect of 10%.** An operator would give a daily series,
the date of a change and the smallest effect they care about, and get one answer
after 28 days: it worked, no effect big enough to matter, it did harm, or can't
tell. Three ways of doing it were tried in December 2026. In all of them the usual
answer would have been "can't tell", so the feature was not released.

The share of 28-day windows where a 10% effect could be detected, judged from the
earlier data alone (95% range, 80% power):

| Approach | Data | Answerable at 10% |
|---|---|---|
| One series, BSTS model | 38 public daily series | 1.9% (16 of 834) |
| One place with comparison places | 54 places in 3 panels | 12.2% |
| Five places changed together, with comparisons | the same 3 panels | 23.1% |

The rule for the last two was set before the data was downloaded or the check run:
at least 25% answerable, with 95% ranges right at least 90% of the time, in two of
the three panels. The first passed in no panel and the second in one.

What was learned:

- **It depends mostly on the data.** With five places changed, 52.7% of windows
  were answerable for rail stations, and under 3% for bicycle counters and
  buildings.
- **The range is about right; the yes/no filter is the problem.** With five
  places, 95% ranges held 95.1% of the time over all windows. Keeping only windows
  that look calm enough to answer favours those where the noise was
  underestimated.

These are development results. The panels named at the top of
`comparison/fetch.py` as reserved were not downloaded for this study.

## Where things are

- `comparison/FEASIBILITY.md`: the comparison studies, with method, tables and how
  to rerun them.
- The single-series version was built and reviewed but not merged. Its code,
  design and results are in
  [pull request #42](https://github.com/clecodes/bsts_nx/pull/42).
- Commit hashes quoted in `comparison/` are on the branch
  [`feat/verdict-comparison`](https://github.com/clecodes/bsts_nx/commits/feat/verdict-comparison),
  which shows that each rule was committed before its result.
