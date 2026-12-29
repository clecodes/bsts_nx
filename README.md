# BstsNx

BstsNx is a pure-Elixir library for Bayesian Structural Time Series (BSTS) models built on top of Nx.
It provides Kalman filtering and smoothing for scalar and multi-dimensional state-space systems,
Gibbs samplers for both local-level and structured composed models, and Causal Impact,
forecasting, and attribution workflows.

## Showcase

See it running at [bsts-nx.fly.dev](https://bsts-nx.fly.dev), where every demo is computed
live by this library. The source is in
[`site/`](https://github.com/clecodes/bsts_nx/blob/main/site/README.md) (Phoenix LiveView).

## Installation

Add the dependency to your `mix.exs`:

```elixir
def deps do
  [
    {:bsts_nx, "~> 0.7"}
  ]
end
```

`bsts_nx` targets the latest Nx stack and requires:

- Elixir `~> 1.19`
- `nx ~> 1.1`
- `emlx ~> 0.6.0` (optional)
- `exla ~> 1.1` (optional)
- `xla ~> 0.11.0` (optional; EXLA 1.1 does not accept 0.12 yet)

If your app or `Mix.install/2` script pins `nx` to `0.6.x` (or any `< 1.1`),
dependency resolution will fail. Upgrade the full graph to Nx 1.1.

On Linux, compile EXLA with Clang (`CC=clang CXX=clang++ mix deps.compile exla`):
GCC rejects the XLA 0.11 headers that EXLA 1.1 depends on. XLA 0.12 fixes this,
but EXLA does not accept it yet.

For `Mix.install/2`, keep everything in a single call and avoid pinning an older Nx:

```elixir
Mix.install([
  {:bsts_nx, "~> 0.7"}
])
```

## Quick start

### Did a change at some places work?

For daily data from several similar places (stores, stations, schools) where only
some get the change, `BstsNx.PlaceStudy` uses the rest as the comparison:

```elixir
# places: %{"north" => %{~D[2024-01-01] => 412, ...}, "south" => %{...}, ...}
BstsNx.PlaceStudy.plan(places, changed: ["north", "south"])
# Before the change: the smallest effect the data could detect after 2, 4 and 8 weeks

BstsNx.PlaceStudy.estimate(places,
  changed: ["north", "south"],
  change_date: ~D[2026-03-02],
  weeks: 4
)
# Afterwards: %{effect: 0.06, lower: -0.02, upper: 0.15, ...}
```

It needs at least 455 days of history and at least three more comparison places than
changed ones. In [one test under rules fixed in advance](https://github.com/clecodes/bsts_nx/blob/main/bench/results/2026-12-26-place-study.md),
on street and subway counts it had not seen, its 95% ranges held 96% to 98% of the time.
From the next release, places may close on one or two
weekdays: [a second test](https://github.com/clecodes/bsts_nx/blob/main/bench/results/2026-12-28-place-study-closing-days.md),
on weekday bus routes and parking zones free on Sundays, gave 94% to 95%.
Other kinds of data have not been tested to that standard. To see it run on synthetic
sales, from a clone of the repository: `mix run examples/place_study.exs`.

If the change happens everywhere at once, `BstsNx.ExperimentPlanner` estimates how long
to run it and what checking the result daily does to false alarms. In
[an audit on real data](https://github.com/clecodes/bsts_nx/blob/main/bench/placebo_audit/README.md), daily checks raised false
alarms more often than the 5% they aim for, so prefer one check at an agreed date.

### Kalman filter (local-level model)

```elixir
obs = [1.0, 2.0, 3.0]
{xs, _ps} =
  BstsNx.KalmanFilter.filter(obs, 1.0, 1.0, 1.0, 1.0, 0.0, 1.0)
  |> Enum.unzip()

Enum.map(xs, &Nx.to_number/1)
#=> [0.666..., 1.5, 2.428...]
```

### Gibbs sampler (local-level model)

```elixir
obs = Enum.map(1..30, fn _ -> :rand.normal() * 2.0 + 10.0 end)

samples =
  BstsNx.GibbsSampler.sample(obs, 50, 0.0, 1.0, 1.0, 1.0,
    burn_in: 25,
    seed: 123
  )

length(samples)
#=> 50
```

### Regression model spec (structured)

```elixir
regressors = Nx.tensor([
  [1.0, 0.5],
  [0.8, 1.2],
  [1.1, 0.9]
])

spec = BstsNx.Components.regression(regressors, var_beta: 0.01, obs_var: 1.0)
```

### Causal Impact

```elixir
pre = Enum.map(1..60, fn _ -> 50.0 + :rand.normal() * 5 end)
post = Enum.map(1..30, fn _ -> 60.0 + :rand.normal() * 5 end)
obs = pre ++ post

result =
  BstsNx.CausalImpact.estimate(obs, {1, 60}, {61, 90},
    num_samples: 100,
    burn_in: 50,
    seed: 42
  )

summary = BstsNx.CausalImpact.summary(result)
summary.cumulative_effect.mean
```

### Audience forecasting with multiple inputs

The [audience forecasting walkthrough](docs/audience-forecasting-workflow.md)
fits daily PUT and share with calendar/event inputs, missing measurements, and
known relative observation variances. It then transforms complete forecast
draws into audience and scheduled delivery risk, with a held-out measurement
report and explicit units and modeling assumptions.

From a clone of the repository:

```bash
mix run examples/audience_forecasting.exs
mix run examples/delivery_scenarios.exs
```

The bundled data are synthetic. Forecast paths include future measurement
noise; the resulting delivery risk illustrates the workflow rather than
establishing a calibrated forecast of latent delivery.

### Operational pipeline mode

High-level pipeline APIs now default to an operational Elixir/Nx lane:
forecast-first fixed-variance filters plus spot attribution. This is the path
intended for Elixir data pipelines and bounded-latency demos.

```elixir
spec = BstsNx.Components.local_level_spec(initial_state: 50.0, initial_cov: 10.0)
spots = [%{id: "spot_1", window_start: 0, window_end: 10}]

# `obs` is the 90-step series from the Causal Impact example above
prepared = BstsNx.Operational.prepare(spec, {1, 60}, {61, 90})

result =
  BstsNx.Operational.run(prepared, obs, spots,
    return: :lists
  )

result.execution.method_used
#=> :scalar_forecast_filter

result =
  BstsNx.Pipeline.run(obs, {1, 60}, {61, 90}, spots, spec,
    mode: :operational
  )

result.execution.method_used
#=> :scalar_forecast_filter
```

Use `baseline: :smooth` only when you explicitly want the older
mask-and-smooth compatibility behavior. Use `return: :tensors` for hot paths
that should keep vector outputs in Nx tensors until presentation time.

Use `mode: :bayesian` when you want the slower Elixir MCMC posterior-draw workflow.
For offline validation and reporting, `BstsNx.RSidecar` can call R's CRAN
`CausalImpact`/`bsts` stack when `Rscript` and those packages are installed.

## Missing observations

`BstsNx.KalmanFilter` supports missing observations as `nil` or `NaN`.
When used in the Gibbs sampler, missing observations (`nil`/`NaN`) are skipped when updating
the observation variance and a warning is logged.

## Backend acceleration (optional)

Add `:exla` and configure Nx in your host application:

```elixir
config :nx, :default_backend, EXLA.Backend
```

EMLX is also supported as an optional backend dependency. For structured BSTS
workflows, EMLX GPU support is currently limited by missing linalg primitives
needed by the Kalman/smoother paths; EMLX CPU, EXLA, and BinaryBackend are the
practical fallback paths today.

To compare backend behavior on a structured workload, from a clone of the
repository:

```bash
mix bench.structured_backends
```

Useful environment overrides include `BSTS_NX_BENCH_BACKENDS`, `BSTS_NX_BENCH_T`,
`BSTS_NX_BENCH_SAMPLES`, `BSTS_NX_BENCH_BURN_IN`, `BSTS_NX_BENCH_CONTROLS`,
`BSTS_NX_BENCH_WARM_RUNS`, `BSTS_NX_BENCH_DTYPE`, `BSTS_NX_BENCH_SEED`, and
`BSTS_NX_BENCH_OUTPUT`.

To compare the speed, accuracy and memory use of two commits:

```bash
bash bench/before_after/run.sh <before> <after>
```

Saved results are in [`bench/results/`](https://github.com/clecodes/bsts_nx/tree/main/bench/results). From a source checkout, open `2026-12-23-speed-race.html` in a
browser to replay the speedup from pull requests #13 to #21.
`2026-12-24-seat-belt-law.html` shows it on real data: did Great Britain's 1983
seat belt law reduce casualties? Rerun that one with
`bash bench/seat_belt_law/run.sh > results.jsonl`.

## Local CI parity

Use the local verifier before opening a PR:

```bash
bash scripts/ci.sh
```

It mirrors the default GitHub Actions lanes by running dependency fetches for
the relevant Mix environments, `MIX_ENV=test mix compile --warnings-as-errors`,
`MIX_ENV=test mix test --exclude external`, `MIX_ENV=dev mix format --check-formatted`,
and `MIX_ENV=dev mix docs`.

Keep heavier or environment-specific checks separate:

```bash
BSTS_NX_TEST_BACKEND=exla mix test test/structured_performance_smoke_test.exs test/utils_safe_solve_test.exs
BSTS_NX_TEST_BACKEND=emlx mix test test/structured_performance_smoke_test.exs test/utils_safe_solve_test.exs
mix test --include slow
mix test --only external
BSTS_NX_ENABLE_R_PARITY=1 mix test test/r_parity_test.exs
```

The R parity lane also requires `Rscript` and the CRAN packages used by the
sidecar tests. In GitHub Actions it is only run from the manual workflow
dispatch input.

## Documentation

- [`docs/roadmap.md`](https://github.com/clecodes/bsts_nx/blob/main/docs/roadmap.md) for where the project is going and what it has shown so far
- `docs/overview.md` for a map of modules and workflows
- `docs/getting-started.md` for an end-to-end starter walkthrough
- `docs/core-modeling.md` for Kalman/smoother/Gibbs/model composition details
- `docs/causal-inference-and-attribution.md` for intervention + attribution workflows
- `docs/forecasting-and-applications.md` for forecasting and domain wrappers
- [Audience Forecasting and Delivery Risk](docs/audience-forecasting-workflow.md) for a complete multi-input example, measurement weights, and trajectory-based delivery calculations
- `docs/synthetic-data-and-validation.md` for scenario generation and calibration
- `docs/module-reference.md` for module-by-module use cases and snippets
- API docs are generated with ExDoc (`mix docs`)

## Status

This is an early-stage implementation with solid support for structured model composition
(trend, seasonal, regression, and composed `ModelSpec`s) and higher-dimensional latent states.
`BstsNx.Operational` ships as the default operational pipeline lane
(`prepare/3,4`, `run/3,4`, `run/5,6`): a compiled-filter path with explicit
execution metadata, intended for Elixir data pipelines and bounded-latency
demos. Optional R-backed offline parity/reporting is also available.

Current limitations remain in some paths:

- compiled `defn` filter/smoother paths are scalar-oriented;
- structured Gibbs samplers currently learn a diagonal `Q` and scalar observation variance `R`;
- structured MCMC workflows currently target scalar observations per time step.

The near-term direction is measuring the effect of changes on real cases outside
this project. The goal is not to outpace CRAN `bsts`/`CausalImpact` immediately, but to make
causal impact and attribution usable inside Elixir systems while using R as a
reference.

What comes next, and what is parked, is in the [roadmap](https://github.com/clecodes/bsts_nx/blob/main/docs/roadmap.md).

## Licence

LGPL-2.1-only. See `LICENSE`.
