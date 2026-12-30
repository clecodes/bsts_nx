# Forecasting and Applications

This guide explains forecasting APIs and domain-specific wrappers.

For a runnable workflow with daily measurements, several calendar inputs,
missing values, measurement reliability, a held-out forecast window, and
scheduled audience delivery, start with
[Audience Forecasting and Delivery Risk](audience-forecasting-workflow.md).

## 1. Generic Forecasting (`BstsNx.Forecaster`)

Use this for direct probabilistic forecasts with optional seasonality/regressors.

```elixir
fit = BstsNx.Forecaster.fit(training_data,
  seasonality: 7,
  num_samples: 300,
  seed: 42
)

forecast = BstsNx.Forecaster.predict(fit, horizon: 14)
{forecast.mean, forecast.lower, forecast.upper}
```

One-shot helper:

```elixir
forecast = BstsNx.Forecaster.fit_predict(training_data, 14, seasonality: 7)
```

## 2. Measurement-weighted forecasting

`BstsNx.Forecaster` accepts known positive relative observation-variance
weights for scalar observations whose measurement reliability changes over
time. It fits `R_t = sigma_r^2 * weight_t`, learning the common scale while
treating the weights as known reliability information.

```elixir
fit =
  BstsNx.Forecaster.fit(
    observations,
    seasonality: 7,
    regressors: historical_x,
    observation_variance_weights: historical_relative_variances,
    num_samples: 300,
    burn_in: 150,
    seed: 42
  )

forecast_result =
  BstsNx.Forecaster.predict(
    fit,
    horizon: 14,
    future_regressors: future_x,
    future_observation_variance_weights: future_relative_variances,
    return: :both,
    format: :tensors,
    seed: 43
  )
```

The returned draw tensor has shape `{draw, horizon}`. Training and prediction
use exact Gaussian prewhitening, so a weight of `4.0` represents four times the
observation variance of a reference period whose weight is `1.0`. These are
relative variance weights, not precision weights: larger values reduce an
observation's influence, while smaller positive values increase it.

Provide one finite, strictly positive weight for every training row, including
dates with a missing observation. Retain those missing observations as `nil`
instead of dropping their dates. Future weights must have length `horizon`;
when a weighted fit receives no future weights, prediction uses reference
weights of `1.0`. Weights must describe variance on the modeled response scale
(for example, logit variance when the response is logit-transformed).

## 3. Joint draws, audience composition, and delivery risk

`BstsNx.Forecast` preserves dependence across future periods and provides
quantiles, weighted sums, threshold probabilities, and shortfall measures.
Given previously fitted `put_fit` and `share_fit` models, generate compatible
draw-bearing results and convert them into the reusable forecast form:

```elixir
put_result =
  BstsNx.Forecaster.predict(put_fit,
    horizon: 14,
    return: :both,
    format: :tensors,
    seed: 43
  )

share_result =
  BstsNx.Forecaster.predict(share_fit,
    horizon: 14,
    return: :both,
    format: :tensors,
    seed: 44
  )

put_forecast = BstsNx.Forecast.new(put_result.draws, alpha: put_result.alpha)
share_forecast = BstsNx.Forecast.new(share_result.draws, alpha: share_result.alpha)
```

Use `return: :draws` instead of `:both` when only trajectories are needed; the
draw-only path avoids computing and sorting unused marginal summaries.
The default is `return: :summary, format: :lists`. A draw-only result does not
include `alpha`; pass the desired `alpha` directly to `Forecast.new/2`.

For television audience forecasting, combine aligned PUT/HUT and share draws
instead of multiplying their marginal means:

```elixir
audience =
  BstsNx.Applications.AudienceForecast.combine(
    put_forecast,
    share_forecast,
    universe_by_period
  )
```

PUT/HUT and share must be proportions, not percentages, and the universe must
use matching person or household units. When fitting logit responses,
inverse-logit **each draw** before composition. The full
[audience walkthrough](audience-forecasting-workflow.md) shows this step and
the associated data-shape requirements.

Evaluate contract-level delivery by weighting and summing each complete
trajectory:

```elixir
risk =
  BstsNx.Applications.MakegoodRisk.evaluate(
    audience,
    exposure_weights,
    guarantee,
    reserve_quantile: 0.10
  )

risk.underdelivery_probability
risk.expected_shortfall
risk.conservative_delivery
```

With audience in persons per spot, exposure weights are scheduled spot counts
and the guarantee is in gross person impressions. `expected_shortfall` averages
positive shortfalls over all draws; `conditional_expected_shortfall` averages
only underdelivering draws. `reserve_quantile: 0.10` selects the 10th-percentile
delivery estimate. It does not reserve ten percent of inventory.

Forecasts being combined must share the same draw count and horizon. Pairing
draws from independently fitted models represents an independence assumption.
When shared future drivers or residual dependence matter, align draws through
explicit common scenarios or fit a joint model; matching random seeds alone is
not a substitute for a dependence model.

`Forecaster.predict/2` simulates future observations, including observation
noise. Composing those paths produces measurement-based audience predictions;
their delivery risk is an illustrative proxy when the intended target is
latent true delivery. See `examples/audience_forecasting.exs` for the fitted
workflow and `examples/delivery_scenarios.exs` for an explicit common-scenario
example of dependence and flight-level aggregation.

## 4. BCT-AR Scaffold Forecaster

`BstsNx.BCT.ARForecaster` is a stable forecasting contract for a future context-tree backend.

```elixir
fit = BstsNx.BCT.ARForecaster.fit(training_data, order: 2, seed: 42)
forecast = BstsNx.BCT.ARForecaster.predict(fit, horizon: 14)
```

Use it when you want AR-style behavior with simulation intervals and a forward-compatible interface.

## 5. Demand Forecasting (`Applications.DemandForecaster`)

Adds demand-specific helpers like safety stock and promotion impact.

```elixir
result = BstsNx.Applications.DemandForecaster.forecast(demand,
  horizon: 14,
  seasonality: 7,
  num_samples: 200,
  seed: 42
)

stock = BstsNx.Applications.DemandForecaster.safety_stock(result,
  service_level: 0.95,
  lead_time: 3
)
```

With regressors:

```elixir
BstsNx.Applications.DemandForecaster.forecast(demand,
  horizon: 14,
  regressors: %{training: train_x, future: future_x}
)
```

## 6. Marketing Lift (`Applications.MarketingLift`)

Measures campaign incrementality and handles overlap across campaigns.

```elixir
campaign = %{
  name: "spring_promo",
  start_index: 31,
  end_index: 45,
  baseline_start: 1,
  baseline_end: 30
}

result = BstsNx.Applications.MarketingLift.measure_lift(observations, campaign)
result.effect
```

## 7. Policy Evaluation (`Applications.PolicyEvaluator`)

Interrupted time-series API for policy/regulatory interventions.

```elixir
intervention = %{
  intervention_name: "new_policy",
  intervention_date_index: 37,
  pre_period_start: 1
}

result = BstsNx.Applications.PolicyEvaluator.evaluate(observations, intervention)
result.report
```

## 8. Anomaly Detection (`Applications.AnomalyDetector`)

Fits baseline behavior and scores anomalies with calibrated probabilities.

```elixir
detector = BstsNx.Applications.AnomalyDetector.fit(training_data,
  method: :filter,
  alpha: 0.01
)

scores = BstsNx.Applications.AnomalyDetector.score(detector, new_data)
```

Use `score_one/2` for streaming one-point-at-a-time updates.

## 9. TV Attribution (`Applications.TVAttribution`)

Domain wrapper over pipeline + attribution + rolling baselines.

```elixir
result = BstsNx.Applications.TVAttribution.attribute(observations, spots,
  pre_period: {1, 1000},
  post_period: {1001, 1100},
  seasonality: 96
)

result.spots
```

The default mode is a fast filter with no MCMC, so sampling options do nothing
there. Pass `mode: :bayesian` with `:num_samples` and `:seed` for posterior draws.

If you already have a baseline, call `attribute_from_baseline/4` directly.

## 10. One Upcoming Event (`BstsNx.EventForecast`)

Use this for separate events rather than a regular daily series: a match, a concert, a
launch. It answers one request at a time from similar past events, without sampling, so
it suits an estimate worked out while someone waits.

```elixir
# Now and then: how much does each name add or take away?
learned = BstsNx.EventForecast.learn_label_effects(past_events)

# Per request: the past events of this kind at this place, oldest first
result =
  BstsNx.EventForecast.forecast(history, %{features: %{evening: true}, labels: ["harbour"]},
    obs_var: 0.05,
    process_var: 0.001,
    label_effects: learned.effects
  )

:math.exp(result.mean)
```

Values here are logarithms, so effects are percentages. You set the variances; try a few on
older events, then check the choice on later ones.

The range does not allow for error in the variances or the label effects, so it can be too
narrow. `BstsNx.EventBacktest` replays past events to find out, and corrects it:

```elixir
settings = [obs_var: 0.05, process_var: 0.001, label_effects: learned.effects]

# Forecast each past event from only what was known 28 days before it
results = BstsNx.EventBacktest.run(recent_events, settings, lead: 28)

check = BstsNx.EventBacktest.check_ranges(results, alpha: 0.2)
{check.uncorrected.held, check.corrected.held}

scale = BstsNx.EventBacktest.range_scale(results, alpha: 0.2) || 1.0
BstsNx.EventForecast.forecast(history, event, settings ++ [alpha: 0.2, range_scale: scale])
```

Learn label effects only from events before the ones replayed, or pass `run/3` a function
that learns them again for each cutoff. The correction assumes future misses look like past
ones, so a kind of event with no precedent can still fall outside.

`mix run examples/event_forecasting.exs` runs both steps on synthetic concert attendance and
checks the ranges on concerts held back.
