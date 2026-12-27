# One-shot verdict: design

An operator gives a daily series, a change date and the smallest effect they care
about. They get one answer. It is one analysis of a window fixed in advance, not
repeated monitoring. The code cannot check that the date and settings were chosen
before seeing outcomes; the documentation says they have to be.

`lib/bsts_nx/effect_verdict.ex` is the implementation and the reference for
details.

## API

```elixir
plan = EffectVerdict.check(series, change_date: date, smallest_effect: 0.10)
result = EffectVerdict.evaluate(plan, series)
```

Options: `:change_date`, `:smallest_effect` (`m`, a fraction), `:good` (`:up` or
`:down`), `:ignore` (dates named in advance). Percent effects over 28 days only.
`check/2` reads nothing on or after the change date and returns a frozen plan:
settings, fitted variances, interval inflation. The fit seed is fixed, so there
is nothing to reroll.

Verdicts: `:worked`, `:no_material_effect`, `:harmed`, `:cant_tell` (with a
reason and what would settle it). `:harmed` is a fourth value, not a kind of
"can't tell", because harm has to be reported as harm.

## Decision

`e` is the mean over the counted days of log actual minus log forecast, `s` the
model's sd for it, `c` the inflation from the backtests, and the range is
`e -/+ 2.306 c s` (Student t, 8 degrees of freedom). With `L = log(1 - m)` and
`U = log(1 + m)`:

| Range | Verdict (`good: :up`) |
|---|---|
| inside `(L, U)` | no material effect |
| at or above `U` | worked |
| at or below `L` | harmed |
| otherwise, excluding zero | can't tell: size uncertain, with the direction |
| otherwise | can't tell: inconclusive |

All three claims are claims about the whole range. After the outcomes, the other
reasons are `:too_early`, `:missing_outcomes` (more than 2 of 28 days) and
`:zeros_after_change`.

## Gate (history only)

The history is the 454 days before the change (364 + 90 training days). In order:
`:short_history`, `:too_early` (data stops more than 7 days before the change),
`:missing_history` (over 10%, or more than 7 in a row),
`:non_positive_history`, `:no_variation`; then, after fitting, with eight
back-to-back 28-day blocks each forecast from the 90 days before it
(`z_k = e_k / s_k`, `c = max(1, rms z)`):

| Reason | Declines when |
|---|---|
| `:trending_history` | `abs(mean z_k) sqrt(8) > 2.306 c` |
| `:unstable_history` | `rms z > 1.5` |
| `:seasonal_history` | the block 364 days before the change has `abs(z) > 2.306 c` |
| `:too_noisy` | `(2.306 + 0.842) c s > U` |
| `:trending_history` | `abs(mean e_k) > U / 4` |

`check/2` never suggests a larger `m`; how much matters is a business question.
Outcomes cannot change the gate. Days lost after the change give a separate
reason.

The model is the placebo audit's `:careful` model (drifting level, weekly
pattern, weak priors), now `EffectVerdict.model/1`, on the log of the last 90
days in units of their own mean and sd.

## Critique: what was adopted and what was not

The review's simulation numbers came from a Gaussian toy, not BstsNx fits.

1. **"Worked" near a coin flip below `m`. Adopted, the strict form.** "Worked"
   now needs the whole range at or beyond `m`, symmetric with "no material
   effect". Rejected: keeping the point rule with a warning (24% "worked" at
   0.8`m`), and a threshold at a declared fraction of `m` (one more arbitrary
   number). Cost: true effects between `m` and about 1.5`m` mostly get "can't
   tell, probably helped".
2. **Calibration and a baseline to beat. Adopted:** a coverage rule, a naive
   pre/post baseline, arms at 0.8`m`, and the old rules 2 and 6 dropped (the
   minimum window count remains).
3. **Normal quantile with an estimated `c`. Adopted:** t quantile in the range
   and the gate; `c` above 1.5 declines. A true sd about 1.6 times the model's is
   still not covered at the gate's edge, and coverage by `c` and margin is
   reported.
4. **Year end missed by backtests. Adopted:** 454 days of history and a
   year-ago block. Rejected: declining every window that overlaps an absent
   season, since with a year of history none is absent. A single yearly event
   inside the window is checked against one earlier year only.
5. **Trend bias. Adopted** as `:trending_history`. The size test (`U / 4`) runs
   after `:too_noisy`: placed first, it labelled hundreds of merely noisy
   development windows as trends without changing which passed. Rejected: a local linear trend variant, which is
   a second model to validate.
6. **Gate depending on later gaps. Adopted:** the plan is frozen.
7. **Shopping for a verdict. Adopted:** no `:seed`, a frozen plan, no advice to
   raise `m`. Calling `check/2` again with another `m` is still possible; only
   documentation forbids it. Seed sensitivity is measured in development.
8. **Operating characteristics. Adopted:** `operating.exs` runs the pass rules on
   simulated methods. Safety limits are bounds on interval ends.
9. **Observed power in the advice. Adopted:** no rollout counts.
10. **Dependent series. Adopted:** npm is one cluster, families are left out one
    at a time, 2026 is read out separately, and the data runs to 2026-10-31.
    Reporting lag on the city feeds is not checked in advance (that would mean
    looking); the eight weeks of margin and the 95% rule are the protection.
11. **Missing first training day. Adopted.**
12. **Surface area. Adopted:** no `:horizon`, `:seed`, absolute scale or
    `excludes_zero`. Kept: `:good` and `:ignore`, a sign and a mask, unit-tested
    only. Rejected: folding `:harmed` into three verdicts.

One limit moved while building: the share of large effects found went from 80%
to at least 70%. Under the strict rule 80% is exactly what a correct model gives
at the edge of the gate at `2m`, so a correct method would fail it half the time
there.

## Validation

### Stages

1. **Develop on `series.csv`** and on simulated data. Both have been examined or
   are made up, so results are optimistic. `confirm.csv` is not used.
   Tunable: training days in {90, 180}, the floor on `c` in {1, 1.15, 1.3},
   posterior samples in {100, 200}, the largest `c` in {1.5, 2}. Take the
   setting with the most answers among those meeting the pass rules; if none
   does, the safest, and say so. See `README.md`: none does, and the final run
   is on hold.
2. **Freeze.** Commit code, settings, series list, scoring script and these
   rules.
3. **Final run, once,** on new series. If it fails, these series are spent.

### New series

2023-01-01 to 2026-10-31, one value per day, none in `SERIES` or `CONFIRM` of
the placebo audit. Named here and in `fetch.py`; not downloaded or viewed.

- Wikipedia page views (16): `en vi no el ro th bg ca sr hi bn ms hr sk lt sl`.
- Other Wikimedia projects (5): `en.wiktionary`, `en.wikivoyage`,
  `en.wikisource`, `en.wikiquote`, `commons.wikimedia`.
- npm downloads (12): `debug uuid rxjs prettier mocha yargs dotenv semver glob ws
  minimist cors`.
- MTA ridership (1): mode `SIR`.
- City records, daily row counts (7): Chicago "Traffic Crashes - Crashes" and
  "Building Violations"; NYC "EMS Incident Dispatch Data", "Fire Incident
  Dispatch Data" and "NYPD Arrest Data (Historic)"; Seattle "SPD Crime Data";
  Dallas "Police Incidents".

`fetch.py ids` looks the city datasets up by these titles and reads only the
catalog; `datasets.json` is committed before `fetch.py counts`. A series is
dropped, named and never replaced if the title is not found, the download fails,
or under 95% of days are present. Fewer than 30 usable series: the run does not
count.

```bash
python3 bench/verdict/fetch.py ids
python3 bench/verdict/fetch.py counts
MIX_ENV=test mix run bench/verdict/run.exs bench/verdict/final.csv bench/results/<date>-verdict-final.jsonl
MIX_ENV=test mix run bench/verdict/report.exs bench/results/<date>-verdict-final.jsonl
```

Set none of the `VD_` variables in the final run.

### Windows and arms

The first change date is day `455 + phash2(name, 28)` of a series, then every 28
days while 28 outcome days fit: about 32 windows a series, 1,300 in all. None is dropped for
looking unusual. Each is judged at `m` = 0.10 (decides), 0.05 and 0.20
(reported). A lift `lambda` multiplies all 28 outcome days by `1 + lambda`:

| `lambda` | Correct | Wrong |
|---|---|---|
| 0, `±0.5m`, `±0.8m` | no material effect | worked, harmed |
| `+m`, `+2m` | worked | no material effect, harmed |
| `-m`, `-2m` | harmed | no material effect, worked |

"Can't tell" is neither. At `lambda = 0`, "wrong" includes real events nobody
planted. The **hard arms** are all but `±2m`.

### Measures

Coverage (share of eligible windows whose range contains no change, at
`lambda = 0`); wrong rate (of answers), wrong share (of eligible windows, that is
gate passed) and decline rate per arm; each with counts, series and a 95%
interval from resampling whole series, npm as one (4,000 draws, fixed seed).
Readouts by family, leaving one family out, for 2026 alone, by month of the
change date, and by `c` and by margin `U / detectable`.

The **naive baseline** takes the difference of mean logs, 28 days after against
28 days before, behind the same gate: worked at `U` or more, harmed at `L` or
less, otherwise no material effect.

### Pass rules at `m` = 0.10 (all must hold)

| Rule | Requirement |
|---|---|
| coverage | at least 93%, lower interval end at least 90% |
| hard arms | wrong share in each at most 5%, upper end at most 8% |
| easy arms | wrong share at `±2m` at most 3% each |
| beats naive | wrong share pooled over hard arms below naive's, upper end of the difference below 0 |
| gate passes | at least 20% of windows, with eligible windows from at least 15 series |
| answers at zero | at least 40% of eligible windows |
| finds large effects | worked at `+2m` and harmed at `-2m` in at least 70% of eligible windows |

Fewer than 150 eligible windows: inconclusive, which is not a pass.

These rules cannot show that any one series is calibrated. Planted effects are
clean steps over the whole window; ramps, spikes and late starts are not tested.
A pass supports the percent verdict on daily public series like these.

## Development results

See `README.md` in this directory.
