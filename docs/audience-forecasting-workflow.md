# Audience Forecasting and Delivery Risk

This walkthrough follows daily audience measurements through reliability-aware
fitting, forecasts with several calendar inputs, audience composition, and a
scheduled advertising flight. It uses the public `BstsNx.Forecaster`,
`BstsNx.Forecast`, `BstsNx.Applications.AudienceForecast`, and
`BstsNx.Applications.MakegoodRisk` APIs.

The runnable example uses a synthetic dataset with 70 consecutive daily rows
from June 1 through August 9, 2026: 56 training days and a final 14-day holdout.
It includes weekly patterns, scheduled events, changing measurement precision,
missing measurements, population size, and scheduled spot counts. The data are illustrative, not
measurements from an audience provider.

```bash
mix run examples/audience_forecasting.exs
mix run examples/audience_forecasting.exs --samples 400 --burn-in 400
mix run examples/delivery_scenarios.exs
```

The first command retains 120 draws after 120 burn-in iterations for each of
two models. These are example settings, not evidence of MCMC convergence. The
second command increases that budget. The third example uses small explicit
scenario matrices and does not fit a model.

## 1. Define the quantities and keep dates aligned

For this example, daily audience is:

```text
audience_persons[d, t] = universe_persons[t] * put[d, t] * share[d, t]
delivery_impressions[d] = sum_t(audience_persons[d, t] * scheduled_spots[t])
```

Here `d` identifies a complete draw and `t` identifies a future date. PUT is
persons using television as a proportion of the person universe; share is the
channel's proportion of those viewers. Use fractions such as `0.40` and
`0.15`, not percentage values such as `40` and `15`.

For example, a universe of 1,000,000 persons, PUT of `0.40`, and share of `0.15`
gives 60,000 persons per spot. Two spots give 120,000 gross person impressions
under the example's assumption that the daily audience applies to both spots.
Those impressions can include repeat viewers; they are not unique reach.

A HUT model instead requires a household universe and produces household
audience. Match the universe, viewing measure, share definition, and guarantee
to the same population, geography, demographic, and time window.

| Input or result | Shape | Meaning |
|---|---|---|
| Historical PUT or share measurements | List of length `T` | One proportion or `nil` per date |
| Historical regressors | `{T, p}` tensor | One row per training date, one column per input |
| Historical relative observation variances | Length `T` list or rank-1 tensor | Positive, dimensionless variance multipliers |
| Future regressors | `{H, p}` tensor or nested list | Same columns and ordering as training |
| Future relative observation variances | Length `H` list or rank-1 tensor | Planned future measurement variances relative to the reference |
| PUT, share, or audience trajectories | `{D, H}` | Rows are whole future paths; columns are matching dates |
| Universe | Scalar, `{H}`, or `{D, H}` | Persons in the PUT example; a matching `Forecast` is also accepted |
| Scheduled spots | Length `H` list or rank-1 tensor | Finite non-negative exposure counts; zero means no spots |
| Guarantee and delivery | Scalar per contract/draw | Gross impressions in the same units |
| Aggregated delivery forecast | `{D, 1}` | One flight total for each complete trajectory |

The runnable fit uses `T = 56`, `H = 14`, and `p = 3`: weekly sine, weekly
cosine, and a scheduled-event indicator. The CSV is
`examples/data/audience_daily.csv`; its loader and model preparation live in
`examples/support/audience_workflow.exs`.

| CSV column | Meaning |
|---|---|
| `date` | Daily ISO 8601 date |
| `put`, `share` | Measured proportions; blank means missing |
| `put_effective_n`, `share_effective_n` | Positive synthetic effective sample sizes for the separate measurement models |
| `scheduled_event` | Known event indicator, `0` or `1` |
| `universe` | Population in persons |
| `spots` | Scheduled spot count for that date |

Keep a row for every date when PUT or share is missing. Convert blank
measurements to `nil` and preserve that date's regressors and positive variance
weight. Dropping dates would shift the weekly pattern and the future schedule;
replacing a missing value with zero would invent an observation. Each series
can have a different missingness pattern on the same calendar.

## 2. Put measurement reliability on the modeled scale

The Gaussian observation model uses known *relative variances*:

```text
R_t = sigma_r_squared * weight_t
```

The sampler learns `sigma_r_squared`. A weight of `4.0` means four times the
reference observation variance, or twice its standard deviation. A weight of
`0.25` means one quarter of the variance. Larger weights mean less precise
measurements. Passing precision directly reverses that relationship.

All supplied weights must be finite and strictly positive, including weights
for dates whose observation is missing. Omit the option for the ordinary
unweighted model. Do not use zero to suppress a measurement; retain the date
with a missing observation instead.

The example models PUT and share on the logit scale:

```elixir
logit = fn p -> :math.log(p / (1.0 - p)) end

logit_observations =
  Enum.map(proportions, fn
    nil -> nil
    p -> logit.(p)
  end)
```

Observed proportions must be strictly between zero and one for this
transformation. The fixture satisfies that condition. Real zeros or ones
need an explicit measurement model or a justified preprocessing policy;
silently clipping them changes the input data.

The fixture's synthetic measurement model assumes logit observation variance
is proportional to `1000 / effective_sample_size`, with 1,000 as the reference
effective sample size. The sample-size columns therefore produce relative
variances **on the logit scale**. This is an assumption of the generated data,
not a general conversion
from an audience panel size to measurement variance. For real inputs, use
variance estimates appropriate to the response transformation and the
provider's measurement design.

`ObservationWeights` applies exact Gaussian prewhitening internally: it divides
both the observation and its observation row by `sqrt(weight_t)`. Callers pass
the original logit observations and weights; do not prewhiten them again.

## 3. Fit the historical window and predict known future inputs

The example fits separate local-level-plus-regression models for logit PUT
and logit share. Weekly sine and cosine supply the repeating calendar pattern;
the scheduled-event column supplies an event input. The model specification
and prior choices are explicit in the supporting script.

This is a multi-input workflow: each fitted model still has one scalar response
per date. Combining the forecasts does not create a multivariate observation
model or estimate residual dependence between PUT and share.

The API calls have this form, with a `model_spec` built for the training rows:

```elixir
fit =
  BstsNx.Forecaster.fit(logit_observations,
    model_spec: model_spec,
    observation_variance_weights: historical_relative_variances,
    num_samples: 120,
    burn_in: 120,
    seed: 101
  )

result =
  BstsNx.Forecaster.predict(fit,
    horizon: 14,
    future_regressors: future_x,
    future_observation_variance_weights: future_relative_variances,
    return: :both,
    format: :tensors,
    alpha: 0.10,
    seed: 102
  )
```

Use distinct seeds for the PUT and share fits and for their simulations. Keep
the 14 holdout outcomes out of both fits and out of regressor construction.
The example's future calendar, event schedule, universe, spot counts, and
measurement precision are assumed known at the forecast origin. If a future
input is uncertain, forecasting it or conditioning on explicit scenarios is
additional modeling work; using its later observed value leaks information.

Supply future regressor rows explicitly. If they are omitted, the API reuses
the last training observation row for all future periods; it does not generate
the weekly calendar or event schedule for you. If training used variance
weights and future weights are omitted, prediction uses reference weights of
`1.0`, not the last historical weight.

`predict/2` defaults to `return: :summary, format: :lists`. Use `:both` when you
need summaries and draws, or `:draws` when you only need trajectories. The
draw-only result contains `draws`, `horizon`, and `num_draws`; it does not carry
`alpha`. Set `alpha` explicitly when constructing a `Forecast` from that
result. Tensor output has shape `{D, H}`; list output has the same row layout
as a nested list.

## 4. Transform every draw before composing audience

The returned values are on the fitted response scale. Inverse-logit each draw
before multiplying PUT, share, and universe:

```elixir
inverse_logit = fn z -> 1.0 / (1.0 + :math.exp(-z)) end

put_forecast =
  put_result.draws
  |> BstsNx.Forecast.new(alpha: put_result.alpha)
  |> BstsNx.Forecast.map(inverse_logit)

share_forecast =
  share_result.draws
  |> BstsNx.Forecast.new(alpha: share_result.alpha)
  |> BstsNx.Forecast.map(inverse_logit)

audience =
  BstsNx.Applications.AudienceForecast.combine(
    put_forecast,
    share_forecast,
    universe_persons
  )
```

The runnable helper uses a numerically stable inverse-logit implementation.
Transforming a posterior mean is generally different from averaging
transformed draws. Multiplying marginal summaries also loses the paired
uncertainty needed for subsequent risk calculations.

`AudienceForecast.combine/4` checks compatible shapes and a finite,
non-negative universe. It does not enforce proportion bounds or verify units
and date alignment: those remain input-preparation responsibilities.

Each row is a whole future trajectory. Preserve that row through both
composition and aggregation. Separately fitted PUT and share paths are paired
under an independence assumption in the fitted example. Equal draw counts
permit multiplication; they do not establish statistical dependence. Using
the same random seed for both models would not model a shared audience driver.

The forecast trajectories include **future observation noise**, in addition
to state and parameter uncertainty. After inverse-logit and composition, the
result is a predictive distribution for measurement-derived audience. The
delivery calculation below is therefore an illustrative measurement-based
risk proxy. It is not a fitted distribution of latent true delivery, and
changing future measurement precision can change its reported risk.

## 5. Aggregate the whole flight and interpret the risk

```elixir
risk =
  BstsNx.Applications.MakegoodRisk.evaluate(
    audience,
    scheduled_spots,
    guarantee_impressions,
    reserve_quantile: 0.10
  )

expected_units =
  BstsNx.Applications.MakegoodRisk.expected_makegood_units(
    risk,
    impressions_per_makegood_unit
  )
```

The runnable example uses a 2,500,000-impression flight guarantee and assumes
100,000 impressions per makegood unit. These are explicit scenario inputs,
not quantities learned from the holdout outcomes.

For each draw, `evaluate/4` multiplies each day's audience by that day's spot
count, then sums the flight. It measures the following quantities over the
resulting totals, using equally weighted draws:

| Result | Interpretation |
|---|---|
| `expected_delivery` | Mean flight total |
| `median_delivery` | Median flight total |
| `lower_delivery`, `upper_delivery` | Marginal interval for the flight total using the forecast's `alpha` |
| `underdelivery_probability` | Fraction of totals strictly below the guarantee |
| `expected_shortfall` | Mean of `max(guarantee - delivery, 0)` over **all** draws |
| `conditional_expected_shortfall` | Mean shortfall among underdelivering draws; `0.0` if none underdeliver |
| `conservative_delivery` | Delivery quantile selected by `reserve_quantile` |
| `delivery_forecast` | The `{D, 1}` forecast retained for further analysis |

`reserve_quantile: 0.10` selects a lower delivery quantile; it does not mean
"reserve ten percent of inventory" and does not itself allocate reserve spots.
It is separate from `alpha`, which controls the reported interval. Quantiles
use indexed order statistics of the retained draws, so small examples have
coarse probability and quantile resolution.

Expected shortfall can be positive even when expected delivery exceeds the
guarantee. `expected_makegood_units/2` divides expected shortfall by a positive,
finite impressions-per-unit assumption. Its answer can be fractional and is
an expectation, not a whole-unit reservation policy or a confidence-level
guarantee.

Summing daily lower bounds is not a flight-level lower bound. Shuffling future
columns independently can also change flight risk while leaving each day's
marginal distribution unchanged. Separately, breaking alignment between PUT
and share changes their cross-series dependence.

The deterministic `examples/delivery_scenarios.exs` example starts with two
aligned common-demand scenarios. It compares their totals with the four
equally weighted pairs obtained by assuming independence between the PUT and
share paths:

| Supplied scenario assumption | Delivery totals in gross person impressions | Fraction below 190,000 |
|---|---|---|
| Two aligned common scenarios | 195,000; 183,000 | 50% |
| Four independent path pairs | 195,000; 141,000; 142,500; 183,000 | 75% |

Each component retains its marginal forecasts and complete temporal paths;
the pairing assumption changes the audience result. For the aligned scenarios,
summing the two daily marginal lower bounds gives 63,000, whereas the lower
bound computed after summing complete trajectories is 183,000. The two daily
lower bounds come from different rows.

These supplied scenarios have equal probability. The script does not fit a
joint model or infer scenario probabilities, and its small illustrative
percentages are not calibrated risk estimates.

## 6. Read the holdout report and adapt the example

The fitted example compares predictions with the final 14 days' measurements
using mean absolute error and interval coverage. It scores each series only
where its held-out measurement is present, and scores composed audience where
both PUT and share are present. Audience error is in persons; PUT and share
error is on the proportion scale. These are descriptive results for one
synthetic holdout window. They do not establish calibration, convergence, or
accuracy for a real audience dataset.

To inspect the same results programmatically from an `iex -S mix` session in
a clone of the repository:

```elixir
Code.require_file("examples/support/audience_workflow.exs")
result = Examples.AudienceWorkflow.run(num_samples: 120, burn_in: 120)
BstsNx.Forecast.summary(result.audience)
result.holdout_metrics
result.risk.delivery_forecast
```

When adapting the example, start by preserving its date alignment and units,
replacing its synthetic variance assumptions with justified measurement
variances, and checking which future inputs were available at the forecast
origin. Then assess rolling holdout windows, sampler diagnostics, sensitivity
to priors and sample counts, and the dependence assumptions needed for the
intended delivery decision. If the target is latent delivery, the model and
draw-generation target must distinguish that quantity from future noisy
measurements.

For the other application wrappers, see
[Forecasting and Applications](forecasting-and-applications.md). For the
complete API surface, see [Module Reference](module-reference.md).
