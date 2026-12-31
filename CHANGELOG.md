# Changelog

## 0.9.0 - 2026-12-31

Adds forecasts for one upcoming event, such as a match or a concert, and a way to check and correct their ranges on past events. There are no breaking changes.

- Added `BstsNx.EventForecast` for things that happen as separate events, such as matches, concerts or launches. `forecast/3` gives an estimate and a range for one upcoming event from similar past events, in one filter pass and without sampling. `learn_label_effects/2` learns how much each name (a performer, a visiting side) usually adds or takes away, pulling names with few events towards zero. The variances are set by the caller, and no held-out test on public data has been published for it. Runnable example in `examples/event_forecasting.exs`.
- Added `BstsNx.EventBacktest`, which replays past event forecasts and corrects ranges that are too narrow or too wide. `run/3` forecasts each past event from only what was known a set time before it. `range_scale/2` gives the correction to pass to `EventForecast.forecast/3` as `:range_scale`. `check_ranges/2` shows whether the correction would have worked, using only results known at each cutoff. The last two accept forecasts from any source.

## 0.8.0 - 2026-12-28

Places that close on one or two weekdays now get an answer from `BstsNx.PlaceStudy`. There are no breaking changes.

- `BstsNx.PlaceStudy` now works for places that close on one or two weekdays, such as every Sunday. Those days are left out, and the effect is for the days the place is normally open. Until now such places got no answer. When every place is open all week, results are identical to 0.7.0. In one test under rules fixed in advance, on Chicago bus routes that run Monday to Friday and Austin parking zones that charge Monday to Saturday, the 95% ranges held 93.7% and 94.8% of the time and effects of the promised size were detected 80.3% and 78.8% of the time. The rules are in `bench/place_study/closing_days` and the results in `bench/results/2026-12-28-place-study-closing-days.md`.

## 0.7.0 - 2026-12-27

Adds planning and estimates for changes made at some places and not at others. There are no breaking changes.

- Added a study in `bench/verdict` of whether one analysis can say yes or no about a change. At a smallest effect of 10%, a 28-day window could rarely be judged: 1.9% of windows for one series, 12.2% with comparison places and 23.1% with five places changed together. No library code changed.

- Added `BstsNx.PlaceStudy` for changes made at some places and not at others. `plan/2` gives the smallest effect the data could detect after 2, 4 or 8 weeks, and `estimate/2` gives the effect and its 95% range. In one test under rules fixed in advance, on two new sources (Melbourne street counters and New York subway stations), the ranges held 97.6% and 96.3% of the time and effects of the promised size were detected 82% of the time. The rules are in `bench/place_study` and the results in `bench/results/2026-12-26-place-study.md`. Runnable example in `examples/place_study.exs`.

- Rewrote the roadmap around measuring the effect of changes. The TV forecasting roadmap from September is parked in `docs/internal/tv-forecasting-roadmap.md`.

## 0.6.0 - 2026-12-26

The first release on Hex. Until now `bsts_nx` could only be installed from Git; replace that dependency with `{:bsts_nx, "~> 0.6"}`.

### Breaking changes for Git users

Compared with the `0.5.0` tag from February 2026 (whose `mix.exs` reported `0.1.0`). If you tracked `main`, some of these may already apply to you.

- **Requirements:** Elixir `~> 1.19` (was `~> 1.14`), Nx `~> 1.1` (was `~> 0.6`) and, if you use it, EXLA `~> 1.1` (was `~> 0.6`). Upgrade the whole set together.
- **`Pipeline.run` and `Applications.TVAttribution.attribute/3` no longer run MCMC by default.** They use the operational filter baseline, `:num_samples` and `:burn_in` have no effect on it, and the raw result's `causal_impact` is `nil`. Pass `mode: :bayesian` for posterior draws.
- **Numbers can differ for the same input and seed:** posterior draws shift slightly under Nx 1.x, credible-interval bounds are now linearly interpolated, and overlap groups of more than 12 spots get exact rather than Monte Carlo Shapley allocations. See the list below for details.

### Changes

- Added a placebo audit of `BstsNx.ExperimentPlanner` in `bench/placebo_audit`. On 309 windows of real daily data where nothing was changed, daily monitoring at the adjusted threshold raised a false alarm in 11.0% of cases against a 5% target, and a single check at the end in 4.2%.
- `ExperimentPlanner` monitoring now limits how much one unusual day can count for in the alarm score (`:day_limit`, two standard deviations by default; `nil` restores the previous behaviour), and `calibrate/3`, `peeking/3` and `monitor/4` can leave out days named in advance (`:ignore`). On 236 windows of data the change was not built on, false alarms with daily checks fell from 12.7% to 9.7%. That is better but still above the 5% target, so treat a daily-monitoring alarm on real data as a prompt to look closer. Very large effects now take a few days to raise the alarm (`:earliest_alarm`).
- Added `BstsNx.ExperimentPlanner`. `plan/3` estimates how often an effect would be detected at each candidate duration, the minimum detectable effect, and whether the model holds up on past dates; `peeking/3` measures the false alarm rate of checking a running intervention repeatedly and the threshold that would control it; `monitor/4` applies that threshold to a running intervention; `calibrate/3` fits a spec's variances to history. Runnable example in `examples/experiment_planning.exs`.
- Added a complete audience-forecasting guide and runnable examples with a 70-day synthetic fixture, calendar/event inputs, logit-scale measurement weights, a chronological holdout, and draw-level delivery scenarios. Documented measurement-noise and cross-series dependence assumptions; included the examples in the source package.
- Without a defn compiler, `KalmanFilter.filter_defn/7`, `filter_defn_multi/7`, `Smoother.rts_defn/4`, `rts_defn_matrix/4` and the from-filtered simulation smoothers now run as plain float recursions on `Nx.BinaryBackend` instead of being interpreted one tensor op at a time. Results are bit-identical. The scalar Gibbs sampler also no longer computes an RTS pass it never used.
- Added measurement-weighted forecasting for known heteroskedastic observation reliability, with `R_t = sigma_r^2 * weight_t`, exact Gaussian prewhitening, future observation-variance weights, and backward-compatible joint posterior-draw output from `BstsNx.Forecaster`. Added `BstsNx.Forecast` for draw-preserving summaries and risk operations, plus audience composition and makegood-risk application helpers.
- Causal-impact counterfactuals and `Forecaster` trajectories are simulated for all posterior samples in one compiled call instead of one dispatch sequence per sample. Draws for the same key are identical on the default backend and agree to floating-point rounding under a compiler. Structured forecasts now raise on a non-finite `obs_var`, as scalar ones do, instead of returning NaN.
- Added fully fused MCMC chains for the scalar and structured (non-spike-and-slab) Gibbs samplers: the Kalman filter, simulation smoother and variance resampling for the entire chain now run inside a single `Nx.Defn` while-loop. With a defn compiler configured (`Nx.Defn.global_default_options(compiler: EXLA)`), this collapses thousands of per-iteration dispatches into one compiled program (~19x faster scalar, ~9x faster structured in `mix bench.gibbs_fusion`). Fusion is enabled by default only when a defn compiler is configured; the `:fused` option on `sample/7`, `sample_general/5` and `sample_structured/4` overrides the default, and both paths produce identical draws for the same PRNG key.
- Added `ShapleyAllocator.diminishing_shapley/2`, an exact `O(n log n)` solution of the diminishing-returns game. `SpotAttributor` uses it for overlap groups of more than 6 spots. Groups of more than 12 previously used Monte Carlo, so their allocations change from an estimate to the exact value; `:n_samples` and `:key` no longer affect them.
- Fixed an f32 precision round-trip in `Distributions.gamma_sample_defn/4` and `inv_gamma_sample_defn/4`: numeric (non-tensor) shape/scale parameters were truncated through an f32 tensor before the f64 cast, perturbing posterior parameters such as the structured sampler's observation-variance scale.
- Fixed the cumulative-effect standard deviation of `CausalImpact.estimate_from_filter/3`, which paired the smoother gains with the earlier step's covariance instead of the later one and so was wrong away from steady state. The structured estimator already used the right formula; it now evaluates it in time linear, not cubic, in the intervention length.
- Added `mix bench.gibbs_fusion` comparing stepwise vs fused Gibbs chains per backend.
- `RollingBaseline.counterfactual/3` and structured `AnomalyDetector` scoring run one covariance recursion over the pooled posterior instead of one for every draw. Results agree to rounding for valid (non-negative) variances; the zero clamp and `1e-12` floor now apply to the draw-averaged variance rather than to each draw.
- The scalar `sample_general/5` Gibbs path now uses the compiled scalar Kalman filter and smoother handoff while preserving f64 parity with the previous public behavior.
- `BCT.ARForecaster.predict/2` draws all path noise in one vectorized call, with identical forecasts for the same key.
- The project now requires Nx 1.1, on Elixir 1.19. The optional backends move to EXLA 1.1, XLA 0.11 and EMLX 0.6; apps that pin an older Nx must upgrade the whole set together. On Linux, EXLA must be compiled with Clang (`CC=clang CXX=clang++`) until it accepts XLA 0.12, because GCC rejects the XLA 0.11 headers. On the default backend, posterior draws for the same seed shift slightly (about 1e-7 relative for scalar models, up to 1e-4 for structured ones): Nx 0.12 rounded float literals in f64 `defn` code to f32, both in this library and inside Nx functions such as `Nx.erf_inv/1`, and Nx 1.x keeps them at f64. Normal draws, for example, were off by about 5e-8 and are now accurate to f64 precision.
- `Utils.safe_solve/2` now falls back to its jittered solve for singular matrices on EMLX, which reports the failure only when the result is read.
- `CausalImpact.estimate/4` and `estimate_structured/5` keep only the last state and covariance of each posterior draw, which is all they use, instead of the full `{samples, time, state, state}` history.
- Added a structured backend benchmark exposed through `mix bench.structured_backends`; current docs clarify that EMLX GPU structured workflows are limited by missing linalg primitive support and should fall back to EMLX CPU, EXLA, or BinaryBackend.
- Causal impact summaries now use linearly interpolated percentile bounds for credible intervals, matching NumPy/R-style quantile behavior. This can shift published interval endpoints relative to nearest-rank bounds from earlier revisions.
- Review cleanup: R sidecar overrides now trim and validate executable `Rscript` paths, timeout strings are parsed safely, Shapley tie handling uses true relative tolerance, time-weighted Shapley docs match the global recency anchor, anomaly fallback scoring avoids repeated list indexing, and BCT AR fit/predict PRNG splitting is regression-tested.
