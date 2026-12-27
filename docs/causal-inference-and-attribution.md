# Causal Inference and Attribution

This guide covers intervention analysis, causal effect estimation, and overlap-aware attribution.

## 1. Domain-Neutral Intervention Analysis

Use `BstsNx.InterventionAnalysis` for most causal workflows.

```elixir
analysis =
  BstsNx.InterventionAnalysis.analyze(observations, %{
    pre_period: {1, 90},
    post_period: {91, 120}
  },
    seasonality: 7,
    num_samples: 300,
    seed: 42
  )

analysis.summary
analysis.significant?
```

- supports `:mcmc` (default) and `:filter` methods,
- accepts custom model specs,
- supports control series through `ModelBuilder` composition.

## 2. Low-Level Causal Effect API

`BstsNx.CausalImpact` exposes direct estimators:

- `estimate/4`: local-level convenience API,
- `estimate_structured/5`: custom `ModelSpec` for trend/seasonal/regression/composed models,
- `estimate_from_filter/3`: non-MCMC fast path (compiled scalar filter/smoother path).

For most production workflows with covariates or richer model structure, prefer
`estimate_structured/5` (or `InterventionAnalysis` with `:model_spec`).

```elixir
impact = BstsNx.CausalImpact.estimate(observations, {1, 90}, {91, 120}, num_samples: 200)
summary = BstsNx.CausalImpact.summary(impact)
summary.cumulative_effect
```

## 3. Per-Event Attribution (`BstsNx.SpotAttributor`)

Given a counterfactual baseline, attribute lift to individual windows.

```elixir
counterfactual = %{
  mean: baseline_mean,
  variance: baseline_variance,
  obs_variance: 1.0
}

spots = [
  %{id: "a", window_start: 0, window_end: 5},
  %{id: "b", window_start: 3, window_end: 8}
]

result = BstsNx.SpotAttributor.attribute(actual_post_period, spots, counterfactual)
result.attributions
```

Use `attribute_posterior/5` when you already have posterior counterfactual draws and want better uncertainty propagation.

## 4. Overlap Handling with Shapley Values

`BstsNx.ShapleyAllocator` handles fair allocation in overlapping windows.

```elixir
value_fn = fn ids -> length(ids) * 10.0 end
alloc = BstsNx.ShapleyAllocator.allocate(spots, 50.0, value_fn)
```

- exact allocation for smaller groups,
- Monte Carlo approximation for larger groups,
- automatic normalization to coalition total.

## 5. End-to-End Attribution Pipeline

`BstsNx.Pipeline.run/6` is a compatibility adapter over
`BstsNx.CounterfactualStudy`. It defaults to operational moment-based
attribution; pass `mode: :bayesian` for posterior propagation.

```elixir
spec = BstsNx.Components.compose_specs(
  BstsNx.Components.local_level_spec(initial_state: 100.0),
  BstsNx.Components.seasonal_spec(7)
)

result = BstsNx.Pipeline.run(observations, {1, 100}, {101, 120}, spots, spec,
  mode: :bayesian,
  num_samples: 200,
  seed: 42
)

result.attributions
```

## 6. Rolling Production Baselines

`BstsNx.RollingBaseline` is optimized for repeated rolling-window inference.

```elixir
spec = BstsNx.RollingBaseline.build_spec(length(pre_obs), num_seasons: 96)
fit = BstsNx.RollingBaseline.fit(pre_obs, spec, num_samples: 200, seed: 42)
cf = BstsNx.RollingBaseline.counterfactual(fit, post_horizon)
```

With 96 seasons, fitting is very slow on the default backend. Use EXLA for a state
this large.

Warm-start support (`:warm_start`) is useful for daily batch updates.

## 7. Covariate Pre-Selection

`BstsNx.CovariateSelection` selects useful controls using pre-period correlation.

```elixir
selection = BstsNx.CovariateSelection.select(target, candidate_matrix,
  threshold: 0.2,
  max_controls: 5
)

selection.selected_indices
```

## 8. Planning Before the Intervention

`BstsNx.ExperimentPlanner` answers two questions while the design can still change.

**How long should it run?** Fit the variances to history, then ask how often an effect of a given size would be detected at each length:

```elixir
spec = BstsNx.ExperimentPlanner.calibrate(history, spec)
plan = BstsNx.ExperimentPlanner.plan(history, spec, lift: 0.05, durations: [7, 14, 28])

plan.recommendation
# {:run, days}, :underpowered or :false_alarms_too_high
```

Longer is not always better: when the level drifts, forecast uncertainty can grow faster than the accumulated effect. Check `history_check.z_rms` in each row before relying on the plan. A value well above 1 means the model understates uncertainty on your own past data.

**What if someone checks every day?** A 95% interval has a 5% false alarm rate for one look at a time chosen in advance. Stopping at the first interval that excludes zero has a higher rate:

```elixir
peeking = BstsNx.ExperimentPlanner.peeking(spec, length(history), looks: 1..28)

peeking.any_look_rate  # false alarm rate with daily checks
peeking.adjusted_z     # threshold for daily monitoring that brings it back to 5%
```

Once the intervention is running, `monitor/4` applies that threshold at each scheduled look:

```elixir
BstsNx.ExperimentPlanner.monitor(history, outcomes_so_far, spec, peeking).status
# :continue, :effect_detected or :no_effect_detected
```

**What about holidays and outages?** One unusual day early on can look like an effect. In the score that raises the alarm, no single day counts for more than two standard deviations. A very large effect therefore takes a few days to raise the alarm instead of one, and on series that drift a lot from day to day, detection is lower. This helps but is not a guarantee: on real series where nothing was changed, daily monitoring aimed at 5% still raised false alarms in 6% to 10% of cases. Treat an alarm as a prompt to look closer. Change the limit with `day_limit:`, or turn it off with `nil`. To leave out unusual days you know about in advance, pass the same `ignore:` list to `calibrate/3` and `peeking/3`, counted from the start of the history. This makes the model more confident, so it detects more real effects but can also raise more false alarms:

```elixir
christmas = length(history) + 10
spec = BstsNx.ExperimentPlanner.calibrate(history, spec, ignore: [christmas])
peeking = BstsNx.ExperimentPlanner.peeking(spec, length(history), ignore: [christmas])
```

Fix the model, history and look schedule before the intervention starts. Pass `effect:` to `peeking/3` to see how often, and how soon, monitoring would detect an effect of that size. With a stable baseline, monitoring detects less often than one check at the end. With a drifting one it can detect more often, because early evidence is stronger than late evidence.

`plan/3` and `peeking/3` assume the variances are known unless you pass `refit: true`, which re-estimates them in every simulation and is much slower. Pass `truth: other_spec` to see what happens when the model is wrong.

`mix run examples/experiment_planning.exs` runs both, with and without a control series.

## 9. One Verdict After the Change

`BstsNx.EffectVerdict` answers a narrower question than the tools above: the change has happened, so did it work? Give it a daily series, the date of the change and the smallest effect you care about:

```elixir
plan =
  BstsNx.EffectVerdict.check(series, change_date: ~D[2025-06-02], smallest_effect: 0.10)

result = BstsNx.EffectVerdict.evaluate(plan, series)
result.verdict
# :worked, :no_material_effect, :harmed or :cant_tell
```

| Verdict | What the 95% range does, at a smallest effect of 10% |
|---|---|
| `:worked` | lies wholly at +10% or above (at -10% or below with `good: :down`) |
| `:no_material_effect` | lies wholly inside -10% to +10% |
| `:harmed` | lies wholly at the smallest effect or beyond, the wrong way |
| `:cant_tell` | anything else, or the data could not support an answer |

"Worked" is a strong claim: the whole range, not only the best estimate, reaches the smallest effect. An effect close to it therefore usually gets `:cant_tell`, with `:direction` saying which way it points. A result that is merely not significant is never reported as no effect.

**Check the history first.** `check/2` reads nothing on or after the change date. It needs 454 days, repeats the forecast on eight past 28-day blocks and on the same weeks a year earlier, and declines if those forecasts missed or if the history is too noisy to detect the effect you named. `plan.reason` says which, and `plan.settle` what would help. Better to learn this before making the change.

**One look.** The answer covers 28 days, judged once. Fix the change date, the smallest effect and any ignored days before you see the outcomes, and do not ask again with other settings or a longer wait. Use `ExperimentPlanner.monitor/4` to watch a running change.

**Limits.** This is experimental: its error rates have not been confirmed on unseen data, and on public daily series it declined nearly every window at a smallest effect of 10%. The range rests on a model of one series with a drifting level and a weekly pattern. Anything else that changed in those 28 days is counted as your effect. `mix run examples/effect_verdict.exs` shows the four verdicts on synthetic data, and `bench/verdict` in the source repository records how they were tested.

## 10. Validation and Diagnostics

For quality checks of causal pipelines:

- `BstsNx.Validation` for placebo/error/coverage/autocorrelation/stability checks,
- `BstsNx.Diagnostics` for R-hat and ESS convergence metrics.

These modules are critical when calibrating production attribution systems.
