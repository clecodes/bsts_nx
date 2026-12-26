# Run from the repository root:
#
#     mix run examples/experiment_planning.exs
#     mix run examples/experiment_planning.exs --refit
#
# Plans a campaign expected to lift daily sales by 5%, before it runs. The
# history is synthetic: 90 days of sales that share their day-to-day movement
# with a second market where the campaign will not run.
#
# --refit re-estimates the variances in every simulated experiment, as a real
# analysis would, instead of treating them as known. It takes a few minutes.

alias BstsNx.{Components, ExperimentPlanner}

refit? = "--refit" in System.argv()
history_days = 90
durations = [7, 14, 21, 28]
total_days = history_days + List.last(durations)

{rows, _} =
  Enum.map_reduce(1..total_days, {200.0, :rand.seed_s(:exsss, 2026)}, fn _, {level, rand} ->
    {drift, rand} = :rand.normal_s(rand)
    {shared, rand} = :rand.normal_s(rand)
    {own, rand} = :rand.normal_s(rand)
    level = level + 0.8 * drift
    {{level + 8.0 * shared + 4.0 * own, 8.0 * shared}, {level, rand}}
  end)

{sales, control} = Enum.unzip(rows)
history = Enum.take(sales, history_days)

level =
  Components.local_level_spec(
    initial_state: hd(history),
    initial_cov: 100.0,
    process_var: 1.0,
    obs_var: 50.0
  )

# Planning needs control values for the campaign period too. Here they are the
# synthetic future; in practice, supply a forecast or replay a past stretch.
with_control =
  Components.compose_specs(
    level,
    Components.regression_spec(Nx.tensor(Enum.map(control, &[&1])),
      var_beta: 1.0e-5,
      obs_var: 50.0,
      prior_scale: 1.0e-4
    )
    |> Map.put(:obs_prior_scale, level.obs_prior_scale)
  )

percent = fn value -> :erlang.float_to_binary(100.0 * value, decimals: 1) <> "%" end
decimal = fn value -> :erlang.float_to_binary(value * 1.0, decimals: 2) end

describe = fn
  {:run, days} -> "run for #{days} days"
  :underpowered -> "no candidate length reaches 80% detection"
  :false_alarms_too_high -> "false alarms are too frequent to trust the detection rate"
end

simulation =
  if refit?, do: [sims: 200, refit: [num_samples: 60, burn_in: 30]], else: [sims: 4000]

for {label, spec} <- [{"Without a control", level}, {"With a control market", with_control}] do
  spec = ExperimentPlanner.calibrate(history, spec, num_samples: 100)
  plan = ExperimentPlanner.plan(history, spec, [lift: 0.05, durations: durations] ++ simulation)

  IO.puts("\n#{label}: #{describe.(plan.recommendation)}")
  IO.puts("  days  detected  false alarms  smallest detectable lift  past-date z (windows)")

  for row <- plan.rows do
    check = row.history_check
    z_rms = if check.z_rms, do: decimal.(check.z_rms), else: "n/a"

    [
      {Integer.to_string(row.duration), 6},
      {percent.(row.detection_rate), 10},
      {percent.(row.false_alarm_rate), 14},
      {percent.(row.minimum_detectable.lift), 26},
      {"#{z_rms} (#{check.windows})", 23}
    ]
    |> Enum.map(fn {text, width} -> String.pad_leading(text, width) end)
    |> IO.puts()
  end

  # The same 5% lift, per day, that the plan used.
  effect = List.last(plan.rows).effect / List.last(durations)

  peeking =
    ExperimentPlanner.peeking(spec, history_days, [looks: 1..28, effect: effect] ++ simulation)

  IO.puts(
    "  False alarms over 28 days: #{percent.(peeking.final_look_rate)} with one check at the end, " <>
      "#{percent.(peeking.any_look_rate)} when checked daily " <>
      "(+/- #{percent.(2 * peeking.any_look_rate_se)})."
  )

  IO.puts(
    "  Daily monitoring needs a threshold of #{decimal.(peeking.adjusted_z)} standard deviations, " <>
      "not #{decimal.(peeking.z)}, with each day limited to #{decimal.(peeking.day_limit)}."
  )

  monitored = peeking.monitored

  IO.puts(
    "  Checking daily at that threshold detects the lift #{percent.(monitored.detection_rate)} of " <>
      "the time and ends after #{decimal.(monitored.mean_look)} days on average. " <>
      "One check on day 28 detects it #{percent.(monitored.final_look_detection_rate)} of the time."
  )
end
