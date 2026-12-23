# Times public API calls. `run.sh` runs this same file against two commits.
#
#     mix run bench/before_after/speed.exs            # default backend, no compiler
#     BENCH_EXLA=1 mix run bench/before_after/speed.exs
#     BENCH_CASES=tv_attribution,ar_forecast mix run bench/before_after/speed.exs
#
# Each case runs once to warm up, then 2 to 20 more times. Prints one line per
# case: "SPEED <case> <fastest ms> <median ms> <timed runs>".
alias BstsNx.{CausalImpact, Components, Forward, GibbsSampler, Operational, SpotAttributor}
alias BstsNx.BCT.ARForecaster

Logger.configure(level: :error)
exla? = System.get_env("BENCH_EXLA") == "1"

if exla? do
  Nx.global_default_backend(EXLA.Backend)
  Nx.Defn.global_default_options(compiler: EXLA)
end

:rand.seed(:exsss, {1, 2, 3})
f64 = &Nx.tensor(&1, type: {:f, 64})

series = fn n ->
  for i <- 1..n, do: 100.0 + 0.05 * i + 5 * :math.sin(i / 7 * 6.2832) + :rand.normal()
end

trend =
  Components.local_linear_trend_spec(initial_level: 100.0, var_level: 0.5, var_slope: 0.01)

weekly = Components.compose_specs(trend, Components.seasonal_spec(7))
s144 = series.(144)
s720 = series.(720)

tv_obs = for i <- 0..1500, do: 50.0 + 10 * :math.sin(i / 200) + :rand.normal()

tv_counterfactual = %{
  mean: List.duplicate(48.0, 1501),
  variance: List.duplicate(1.0, 1501),
  obs_variance: 1.0
}

tv_spots =
  for i <- 1..200 do
    start = :rand.uniform(1424) - 1
    %{id: "p#{i}", window_start: start, window_end: start + 15}
  end

pooled_draws =
  for _ <- 1..200 do
    %{
      states: [f64.([:rand.normal(), :rand.normal()])],
      state_covs: [Nx.multiply(Nx.eye(2, type: {:f, 64}), 0.3)],
      q_matrix: Nx.multiply(Nx.eye(2, type: {:f, 64}), 0.1),
      obs_var: f64.(1.0)
    }
  end

pooled_f = %{f: Nx.eye(2, type: {:f, 64})}
pooled_h = List.duplicate(Nx.broadcast(f64.(0.5), {1, 2}), 48)

# {name, setup, call}. Only the call is timed.
cases =
  if exla? do
    [
      {"impact_200_exla", fn -> nil end,
       fn _ ->
         CausalImpact.estimate(s144, {1, 100}, {101, 144},
           num_samples: 200,
           burn_in: 100,
           seed: 1
         )
       end}
    ]
  else
    [
      {"tv_attribution", fn -> nil end,
       fn _ -> SpotAttributor.attribute(tv_obs, tv_spots, tv_counterfactual) end},
      {"trend_draws", fn -> nil end,
       fn _ -> GibbsSampler.sample_structured(s144, trend, 4, seed: 1) end},
      {"impact_trend", fn -> nil end,
       fn _ ->
         CausalImpact.estimate_structured(s144, {1, 100}, {101, 144}, trend,
           num_samples: 10,
           burn_in: 5,
           seed: 1
         )
       end},
      {"weekly_forecast", fn -> nil end,
       fn _ ->
         Operational.forecast(Operational.prepare(weekly, {1, 600}, {601, 720}), s720)
       end},
      {"pooled_baseline", fn -> nil end,
       fn _ -> Forward.baseline_moments_from_samples(pooled_draws, pooled_f, pooled_h) end},
      {"filter_impact", fn -> nil end,
       fn _ ->
         CausalImpact.estimate_structured_from_filter(s144, Enum.to_list(100..123), trend)
       end},
      {"ar_forecast", fn -> ARForecaster.fit(s144, order: 2, num_samples: 100) end,
       fn fit -> ARForecaster.predict(fit, horizon: 24, seed: 1) end}
    ]
  end

only = System.get_env("BENCH_CASES")

# Times runs until 4 seconds have passed: at least 2 of them, at most 20.
sample = fn sample, time, runs, spent ->
  if length(runs) >= 20 or (length(runs) >= 2 and spent >= 4_000_000) do
    Enum.sort(runs)
  else
    us = time.()
    sample.(sample, time, [us | runs], spent + us)
  end
end

for {name, setup, call} <- cases, only == nil or name in String.split(only, ",") do
  input = setup.()
  time = fn -> elem(:timer.tc(fn -> call.(input) end), 0) end
  time.()
  runs = sample.(sample, time, [], 0)
  ms = &Float.round(&1 / 1000, 3)

  IO.puts(
    "SPEED #{name} #{ms.(hd(runs))} #{ms.(Enum.at(runs, div(length(runs), 2)))} #{length(runs)}"
  )
end
