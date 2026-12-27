# Validation of the one-shot verdict

Does `BstsNx.EffectVerdict` give right answers, and how often can it answer at
all? `DESIGN.md` has the arms, measures and pass rules.

## Status: do not run the final validation as specified

On development data, at the deciding smallest effect of 10%, the history gate
passes **16 of 834 windows (1.9%)**. The new series should give about 1,300
windows, so about 25 eligible against the 150 needed. The run would almost
certainly be inconclusive, and it would use up the series. Nothing in
`final.csv` has been downloaded.

This is mostly the data, not the code. To detect 10% the model's sd of the
28-day mean must be at most 3.0%. On these series its median is 8.4%, and the
error it actually made on past blocks has a median of 6.4%. One daily series
without a control rarely resolves 10% in 28 days.

The development results below were made with a fit seed derived from the raw
history. Review found that this let a change of units, or integers against
floats, change the answer, so the seed is now fixed. The runs were not repeated:
expect the same picture with different windows near the limits.

Decide these before freezing:

1. **The deciding smallest effect.** At 20% there are 152 eligible windows, but
   two rules fail there on development data: coverage 90.8% (needs 93%) and
   gate passes 18.2% (needs 20%). Changing the level or the rules is a new
   decision, not a detail of this design.
2. **The floor on the inflation `c`.** 1.15 lifts coverage at 20% to 94.4% with
   124 eligible windows; 1.3 to 98.7% with 79. The default is still 1.0. No
   setting passes all rules. The most cautious tried is 1.3, which leaves the
   tool able to answer even less often.
3. **Monte Carlo noise.** With 200 posterior samples another seed moves the
   model's sd by a factor of 0.72 to 1.35 (5th to 95th percentile), and many
   gate decisions with it. See below. This should be fixed or accepted first.

## Development results

`series.csv` has been looked at before, and the rules for reporting a trend were
reordered after seeing these results, so treat every number as optimistic.
Settings: the library defaults. `confirm.csv` was not used.

834 windows from 38 series. Intervals resample whole series, npm as one.

| Smallest effect | 5% | 10% (decides) | 20% |
|---|---|---|---|
| eligible windows | 0 | 16 (8 series) | 152 (20 series) |
| gate passes | 0% | 1.9% [0.6, 4.0] | 18.2% [10.3, 28.7] |
| coverage at no lift | - | 15/16 | 90.8% [86.1, 94.8] |
| wrong share, hard arms | - | 1/112 | 1.4% [0.8, 2.2] |
| method minus naive | - | -23.2 points | -19.7 points |
| no material effect at no lift | - | 13 of 16 | 139 of 152 |
| worked at `+2m` | - | 12 of 16 | 128 of 152 |
| harmed at `-2m` | - | 16 of 16 | 152 of 152 |
| wrong share at `+m`, `-m` | - | 1/16, 0/16 | 7/152, 7/152 |

At `±m` a true effect of exactly the smallest size almost always gets "can't
tell"; the few answers there are half wrong, as the strict rule implies.

Why histories were declined at 10%, all 834 windows at no lift: too noisy 703,
zero values 87 (all npm), seasonal 20, unstable 8, and 3 inconclusive after
passing.

**Coverage and the gate.** Over all 747 fitted windows, ignoring the gate, the
range contained zero in 96.8%. Among windows eligible at 20% it did in 90.8%.
The gate prefers windows where the fitted sd happens to be small, and those are
overconfident. Misses at 20% were 4 of 24 windows starting in November and 3 of
11 in December, against 7 of 117 in other months: the year-ago block has not
removed the year-end problem. No holidays were ignored in the study.

**Families at 20%.** City and transit: 6 misses in 77 eligible; Wikimedia: 8 in
75. npm: no eligible window at any level.

**By `c` and by margin at 20%** (misses of eligible windows). By rms backtest
score: below 0.8, 9 of 81; to 1.0, 4 of 37; to 1.25, 1 of 29; to 1.5, 0 of 5.
By margin `U / detectable`: below 1.25, 3 of 67; to 1.5, 3 of 40; to 2, 7 of 29;
above, 1 of 16. Misses concentrate where the backtests looked calm and the floor
did nothing to widen the range.

**Seed.** The series with windows eligible at 20%, and one more, were refitted with every
seed shifted by one (461 windows, nine arms each). Of 1,539 window-arms eligible
in either run at 20%, eligibility differed in 432 and the verdict in 225; 41
verdicts differed where both runs were eligible. At 10%: 126 and 60 of 216. A
few windows refitted six times each (an uncommitted one-off probe) gave sd spreads of 0.25 to 0.47 on
`cta_bus` at 200 samples, 0.33 to 0.43 at 1,000 and 0.35 to 0.39 at 4,000. The
same history always gets the same answer, but part of that answer is chance.

**Simulated series** (`simulate.exs`, no change, 264 windows from 12 series):
coverage 98.6% at 10% and 98.2% at 20%; wrong share on the hard arms 0.4% and
0.3%; the gate passes 26.5% and 63.6%.

## Can the rules be passed?

`operating.exs` draws windows from a Gaussian toy, with noise like `series.csv`,
and scores them with the same code. 100 repetitions each.

| World | 10%: pass / inconclusive | 20%: pass | 20%: coverage rule holds |
|---|---|---|---|
| model exactly right | 0% / 97% | 22% | 100% |
| mixed, like `series.csv` | 0% / 94% | 22% | 100% |
| true sd twice the model's, unseen by backtests | 0% / 97% | 0% | 0% |

The bad method is caught at 20%. A good one passes only 22% of the time, only
because of the rule that the gate passes 20% of windows. In the toy the gate
passes about that share. The rules need another look before they are frozen.
The toy is kinder than real data: its backtests describe the future exactly.

## Fix in the scripts before a final run

Found in review and still open:

- windows declined after the outcomes leave the coverage denominator, which
  `DESIGN.md` does not say;
- nothing enforces the minimum of 30 usable series, the hash of `final.csv`, the
  backend, or that no `VD_` variable is set;
- `run.exs` resumes a file without checking that its settings match;
- no rule caps wrong answers as a share of the answers given on the hard arms.

## Not tried

`T = 180` (its 544-day history also exceeds the first windows) and 100 posterior
samples. Horizons other than 28 do not exist. `good: :down` and `ignore` have
unit tests only.

## Run it

```bash
# development
MIX_ENV=test mix run bench/verdict/run.exs bench/placebo_audit/series.csv OUT.jsonl
MIX_ENV=test mix run bench/verdict/report.exs OUT.jsonl
MIX_ENV=test mix run bench/verdict/operating.exs 100
VD_SEED=1 MIX_ENV=test mix run bench/verdict/run.exs bench/placebo_audit/series.csv SEED1.jsonl
MIX_ENV=test mix run bench/verdict/flips.exs OUT.jsonl SEED1.jsonl

# the final run, once, after the rules are committed
python3 bench/verdict/fetch.py ids        # then commit datasets.json
python3 bench/verdict/fetch.py counts
MIX_ENV=test mix run bench/verdict/run.exs bench/verdict/final.csv OUT.jsonl
MIX_ENV=test mix run bench/verdict/report.exs OUT.jsonl
```

`fetch.py` has not been run. Its city date column names are unverified.

Data behind this page: `bench/results/2026-12-26-verdict-dev-series.jsonl`,
`...-dev-series-seed1.jsonl` and `...-dev-simulated.jsonl`.
