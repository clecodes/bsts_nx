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
