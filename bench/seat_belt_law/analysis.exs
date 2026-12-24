# Did Great Britain's seat belt law reduce car driver casualties?
#
#     mix run bench/seat_belt_law/analysis.exs                # the law, then 29 fake dates
#     SB_CHECKS=0 mix run bench/seat_belt_law/analysis.exs    # the law only
#     SB_EXLA=1 SB_CHECKS=0 mix run bench/seat_belt_law/analysis.exs
#
# casualties.csv holds monthly car drivers and rear-seat passengers killed or
# seriously injured in Great Britain, January 1969 to December 1984. Source: the
# `Seatbelts` dataset in R, from Harvey (1989) and Durbin and Koopman (2001).
#
# The law took effect on 31 January 1983 and covered front seats only, so
# rear-seat passengers are the control: same roads, weather and traffic, no law.
#
# Each fake date asks the same question of a 23-month window that ended before
# the law. A sound method should find no clear effect there.
#
# Prints one JSON object per analysis. On the default backend, `cpu_seconds` well
# below `seconds` means that other programs held the analysis up.
alias BstsNx.{CausalImpact, Components}

Logger.configure(level: :error)
exla? = System.get_env("SB_EXLA") == "1"

if exla? do
  Nx.global_default_backend(EXLA.Backend)
  Nx.Defn.global_default_options(compiler: EXLA)
end

rows =
  Path.join(__DIR__, "casualties.csv")
  |> File.read!()
  |> String.split("\n", trim: true)
  |> tl()
  |> Enum.map(fn line ->
    [month, drivers, rear] = String.split(line, ",")
    {month, String.to_integer(drivers), String.to_integer(rear)}
  end)

drivers = Enum.map(rows, &elem(&1, 1))
log_drivers = Enum.map(drivers, &:math.log/1)
log_rear = Enum.map(rows, &:math.log(elem(&1, 2)))
rear_mean = Enum.sum(log_rear) / length(log_rear)

# On the log scale: a slowly moving level, a monthly pattern and the control.
noise = [obs_var: 5.0e-3, prior_shape: 2.0]

spec =
  Components.local_level_spec(
    noise ++
      [initial_state: hd(log_drivers), initial_cov: 0.1, process_var: 5.0e-4, prior_scale: 1.0e-3]
  )
  |> Components.compose_specs(
    Components.seasonal_spec(
      12,
      noise ++ [process_var: 1.0e-5, initial_cov: 0.1, prior_scale: 1.0e-5]
    )
  )
  |> Components.compose_specs(
    Components.regression_spec(
      Nx.tensor(Enum.map(log_rear, &[&1 - rear_mean])),
      noise ++ [var_beta: 1.0e-7, prior_scale: 1.0e-7]
    )
  )

# 1-based month numbers.
law = 170
window = 23
last_check = law - window
checks = String.to_integer(System.get_env("SB_CHECKS", "29"))
fake_dates = 61..last_check//3 |> Enum.take(checks)

interval = fn values ->
  sorted = Enum.sort(values)
  at = &Enum.at(sorted, round(&1 * (length(sorted) - 1)))
  [Enum.sum(values) / length(values), at.(0.025), at.(0.975)]
end

for start <- [law | fake_dates] do
  {cpu_before, _} = :erlang.statistics(:runtime)

  {us, impact} =
    :timer.tc(fn ->
      CausalImpact.estimate_structured(
        log_drivers,
        {1, start - 1},
        {start, start + window - 1},
        spec,
        num_samples: 200,
        burn_in: 100,
        seed: 1
      )
    end)

  {cpu_after, _} = :erlang.statistics(:runtime)

  expected = Enum.map(impact.counterfactual, fn draw -> Enum.map(draw, &:math.exp/1) end)
  actual = drivers |> Enum.slice(start - 1, window) |> Enum.sum()

  [change, low, high] =
    interval.(Enum.map(expected, &(100 * (actual / Enum.sum(&1) - 1))))

  [avoided, avoided_low, avoided_high] = interval.(Enum.map(expected, &(Enum.sum(&1) - actual)))

  round_to = fn list, digits -> Enum.map(list, &Float.round(&1 / 1, digits)) end

  IO.puts(
    JSON.encode!(%{
      start: start,
      month: rows |> Enum.at(start - 1) |> elem(0),
      exla: exla?,
      seconds: Float.round(us / 1_000_000, 3),
      cpu_seconds: (cpu_after - cpu_before) / 1000,
      change_percent: round_to.([change, low, high], 2),
      avoided: round_to.([avoided, avoided_low, avoided_high], 0),
      expected: expected |> Enum.zip_with(&round_to.(interval.(&1), 0))
    })
  )
end
