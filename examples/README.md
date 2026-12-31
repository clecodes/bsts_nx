# Runnable examples

Run these commands from a clone of the repository after `mix deps.get`:

```sh
mix run examples/audience_forecasting.exs
mix run examples/delivery_scenarios.exs
mix run examples/experiment_planning.exs
mix run examples/place_study.exs
mix run examples/event_forecasting.exs
```

The [audience workflow guide](../docs/audience-forecasting-workflow.md) explains
the data contract, model, assumptions, and risk metrics.

| Example | What it demonstrates |
| --- | --- |
| [Audience forecasting](audience_forecasting.exs) | Fit two measurement-weighted response series using calendar and event regressors; transform posterior paths to proportions; combine with a universe; evaluate a spot schedule; score held-out observations. |
| [Delivery scenarios](delivery_scenarios.exs) | Hand-specified common scenarios, an exact independent cross-product comparison, and why contract intervals must be computed from complete trajectories. No MCMC required. |
| [Experiment planning](experiment_planning.exs) | Choose how long to run an intervention, compare designs with and without a control series, and measure the false alarm rate of checking daily. Synthetic data. Add `--refit` to re-estimate variances in every simulation. |
| [Place study](place_study.exs) | Two of 12 stores get a change. See how small an effect the data could detect, then estimate the effect and compare it with the planted one. Synthetic data. |
| [Event forecasting](event_forecasting.exs) | Learn how much each performer adds to attendance, forecast one concert in a single call, then replay later concerts to count how often the ranges hold and correct them. Synthetic data. |

The audience forecasting example defaults to 120 retained draws and 120 burn-in iterations
per series on BinaryBackend. It prints per-day audience intervals, flight risk,
and holdout scores. For a longer run:

```sh
mix run examples/audience_forecasting.exs --samples 400 --burn-in 400
```

More draws alone do not establish convergence, calibration, or suitability for
a commercial guarantee. The small defaults make the full workflow easy to run.

## Data provenance

[audience_daily.csv](data/audience_daily.csv) is a checked-in **synthetic**
fixture, not observed television or customer data. It contains one aligned row
per day from June 1 through August 9, 2026. The first 56 rows are training data;
the final 14 rows are a chronological holdout. The loader in
[audience_workflow.exs](support/audience_workflow.exs) retains blank measurements
as `nil` and checks that dates are consecutive and ordered.

| Column | Meaning |
| --- | --- |
| `date` | Daily observation date; the same market, demographic, and daypart throughout. |
| `put` | Persons using television, as a proportion of the persons universe. |
| `share` | Channel share of viewing persons, also a proportion. |
| `put_effective_n`, `share_effective_n` | Synthetic measurement-quality inputs; future values are planned panel quality. |
| `scheduled_event` | A binary event feature known before the forecast origin. |
| `universe` | Number of persons in the target population. |
| `spots` | Planned nonnegative daily spot count; multiplying by per-spot audience yields gross impressions, not unique reach. |

The generator used seed `20260906`, slowly moving latent logit levels, weekly
sine/cosine effects, an event effect, and independent Gaussian measurement
errors. Reference logit measurement standard deviations were `0.12` for PUT
and `0.10` for share. Measurement variance was scaled by `1000 / effective_n`.
This makes those weights known by construction **on the logit scale**; it is
not a claim about a generic binomial survey or how to infer effective sample
size from raw panel counts. Values were rounded to eight decimal places.
PUT is missing on June 19; share is missing on July 10. Their dates and positive
measurement weights remain in the training arrays.

Only dates, scheduled events, planned measurement quality, the universe, and
spot counts are read for the forecast horizon. Holdout PUT/share observations
are used afterward for scoring. The audience prediction is a product of
predicted **measurements**, which include observation noise. Its risk output
is an illustrative measured-audience proxy; it is not a noise-free latent
delivery forecast. Both examples use synthetic inputs and make their
dependence assumptions explicit.
