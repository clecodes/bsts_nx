defmodule PlaceboAudit do
  @moduledoc """
  The parts of the placebo audit that do not depend on how it is run.

  See README.md in this directory for the design, which was fixed before the
  audit first ran on real data.
  """

  alias BstsNx.{Components, ExperimentPlanner, ModelBuilder}

  @pre_count 90
  @horizon 28
  @window @pre_count + @horizon
  @alpha 0.05
  @lift 0.10

  # The stopping rules agreed in advance.
  @max_false_alarm_rate 0.10
  @max_median_z_rms 1.3

  def pre_count, do: @pre_count
  def window_length, do: @window

  # ---------------------------------------------------------------------------
  # Windows
  # ---------------------------------------------------------------------------

  @doc "Reads series.csv into `%{name => %{date => value}}`."
  def load(path) do
    path
    |> File.stream!()
    |> Stream.drop(1)
    |> Enum.reduce(%{}, fn line, acc ->
      [name, date, value] = line |> String.trim() |> String.split(",")
      day = Date.from_iso8601!(date)
      {value, ""} = Float.parse(value)
      Map.update(acc, name, %{day => value}, &Map.put(&1, day, value))
    end)
  end

  @doc """
  Cuts every series into back-to-back windows, starting `offset/1` days in.

  Returns `{windows, dropped}`. A window with a missing or non-positive day is
  dropped, because the analysis is on the log scale and takes no gaps.
  """
  def windows(series, offset \\ &offset/1) do
    series
    |> Enum.sort()
    |> Enum.flat_map(fn {name, values} ->
      {first, last} = values |> Map.keys() |> Enum.min_max_by(& &1, Date)
      first = Date.add(first, offset.(name))

      for index <- 0..(div(Date.diff(last, first) + 1, @window) - 1)//1 do
        start = Date.add(first, index * @window)
        days = Enum.map(0..(@window - 1), &Date.add(start, &1))

        %{
          id: "#{name}/#{index}",
          series: name,
          intervention: Enum.at(days, @pre_count),
          values: Enum.map(days, &Map.get(values, &1))
        }
      end
    end)
    |> Enum.split_with(fn window ->
      Enum.all?(window.values, &(is_number(&1) and &1 > 0))
    end)
  end

  @doc """
  Days to skip at the start of a series, from its name alone.

  Without this, every series would be tested on the same few calendar dates.
  """
  def offset(name), do: :erlang.phash2(name, @window)

  # ---------------------------------------------------------------------------
  # Models
  # ---------------------------------------------------------------------------

  @doc """
  Puts a window on the log scale, in units of its own pre-period.

  Returns `{pre, post, effect}`, where `effect` is what the planted lift adds to
  each day in those units. Only the pre-period sets the units.
  """
  def standardise(values) do
    logs = Enum.map(values, &:math.log/1)
    {pre, post} = Enum.split(logs, @pre_count)
    mean = Enum.sum(pre) / @pre_count
    sd = :math.sqrt(Enum.sum_by(pre, &((&1 - mean) ** 2)) / (@pre_count - 1))
    sd = max(sd, 1.0e-6)
    scale = fn values -> Enum.map(values, &((&1 - mean) / sd)) end
    {scale.(pre), scale.(post), :math.log(1.0 + @lift) / sd}
  end

  @doc """
  The model before fitting.

    * `:careful` — a drifting level and a weekly pattern, with weak priors that
      expect day-to-day drift to be small next to the noise
    * `:defaults` — what the library builds when given only `seasonality: 7`
  """
  def spec(:careful, pre) do
    noise = [prior_shape: 1.0, obs_var: 0.5]

    level =
      Components.local_level_spec(
        noise ++
          [initial_state: hd(pre), initial_cov: 1.0, process_var: 0.01, prior_scale: 0.01]
      )

    weekly =
      Components.seasonal_spec(
        7,
        noise ++ [initial_cov: 1.0, process_var: 0.001, prior_scale: 0.001]
      )

    %{Components.compose_specs(level, weekly) | obs_prior_scale: 0.1}
  end

  def spec(:defaults, pre) do
    {spec, :structured} = ModelBuilder.build_spec(pre, seasonality: 7)
    spec
  end

  @doc "Fits the variances and returns them as plain numbers."
  def fit(model, pre, seed, ignore \\ []) do
    fitted = ExperimentPlanner.calibrate(pre, spec(model, pre), seed: seed, ignore: ignore)
    %{q: Enum.map(fitted.q_specs, & &1.initial), obs_var: fitted.obs_var}
  end

  @doc "The model with variances from `fit/3`."
  def fitted_spec(model, pre, %{q: q, obs_var: obs_var}) do
    spec = spec(model, pre)
    q_specs = Enum.zip_with(spec.q_specs, q, &%{&1 | initial: &2})
    %{spec | q_specs: q_specs, obs_var: obs_var}
  end

  @doc """
  Draws a window from the fitted model itself, starting from its prior state.

  This is the world in which the planner's assumptions hold exactly. Any false
  alarms above the target here come from estimating the variances, not from the
  real world being different from the model.
  """
  def simulate(spec, seed) do
    f = Nx.to_list(spec.f)
    h = Nx.to_flat_list(spec.h)
    size = length(h)
    q = Map.new(spec.q_specs, &{&1.dim_index, :math.sqrt(&1.initial)})
    q_sds = Enum.map(0..(size - 1), &Map.get(q, &1, 0.0))
    p0_sds = spec.p0 |> Nx.take_diagonal() |> Nx.to_flat_list() |> Enum.map(&:math.sqrt/1)
    obs_sd = :math.sqrt(spec.obs_var)

    {x0, rand} = jitter(Nx.to_flat_list(spec.x0), p0_sds, :rand.seed_s(:exsss, seed))

    {values, _} =
      Enum.map_reduce(1..@window, {x0, rand}, fn _, {x, rand} ->
        {x, rand} = f |> Enum.map(&dot(&1, x)) |> jitter(q_sds, rand)
        {noise, rand} = :rand.normal_s(rand)
        {dot(h, x) + obs_sd * noise, {x, rand}}
      end)

    Enum.split(values, @pre_count)
  end

  defp jitter(values, sds, rand) do
    Enum.zip(values, sds)
    |> Enum.map_reduce(rand, fn {value, sd}, rand ->
      {noise, rand} = :rand.normal_s(rand)
      {value + sd * noise, rand}
    end)
  end

  defp dot(a, b), do: Enum.zip_reduce(a, b, 0.0, fn x, y, acc -> acc + x * y end)

  # ---------------------------------------------------------------------------
  # The analysis under audit
  # ---------------------------------------------------------------------------

  @doc """
  Positions in a window that fall on well-known holidays, counted from 1.

  24 December to 1 January for every series. Series counted in the United States
  add its federal holidays and the day after Thanksgiving.
  """
  def holidays(%{series: series, intervention: intervention}) do
    first = Date.add(intervention, -@pre_count)
    us? = not String.starts_with?(series, ["wikipedia_", "npm_"])

    for position <- 1..@window,
        day = Date.add(first, position - 1),
        year_end?(day) or (us? and us_holiday?(day)),
        do: position
  end

  defp year_end?(%{month: month, day: day}),
    do: (month == 12 and day >= 24) or {month, day} == {1, 1}

  defp us_holiday?(%{month: month, day: day} = date) do
    # Which Monday, Tuesday, ... of the month this is.
    nth = div(day - 1, 7) + 1

    case {month, Date.day_of_week(date)} do
      {1, 1} -> nth == 3
      {2, 1} -> nth == 3
      {5, 1} -> day >= 25
      {9, 1} -> nth == 1
      {10, 1} -> nth == 2
      {11, 4} -> nth == 4
      {11, 5} -> div(day - 2, 7) + 1 == 4
      _ -> false
    end or {month, day} in [{6, 19}, {7, 4}, {11, 11}]
  end

  @doc """
  Runs the shipped `peeking/3` and `monitor/4` on one window.

  `effect` is the planted lift per day in the units of the series. Options go to
  `peeking/3`. The first audit ran before the day limit existed, so it passes
  `day_limit: nil`.
  """
  def analyse(spec, pre, post, effect, opts \\ []) do
    peeking =
      ExperimentPlanner.peeking(
        spec,
        @pre_count,
        [looks: 1..@horizon, alpha: @alpha] ++
          Keyword.take(opts, [:sims, :seed, :day_limit, :ignore])
      )

    usual = %{peeking | adjusted_z: peeking.z, day_limit: nil}
    # A threshold nothing can reach, so that every look is evaluated.
    all_looks = ExperimentPlanner.monitor(pre, post, spec, %{peeking | adjusted_z: 1.0e12}).looks
    last = List.last(all_looks)
    lifted = ExperimentPlanner.monitor(pre, Enum.map(post, &(&1 + effect)), spec, peeking)

    %{
      adjusted_z: peeking.adjusted_z,
      predicted_daily_rate: peeking.any_look_rate,
      false_alarm: detected?(ExperimentPlanner.monitor(pre, post, spec, peeking)),
      daily_unadjusted: detected?(ExperimentPlanner.monitor(pre, post, spec, usual)),
      final_only: abs(last.effect / last.sd) > peeking.z,
      final_z: last.effect / last.sd,
      lift_detected: detected?(lifted) and List.last(lifted.looks).effect > 0
    }
  end

  defp detected?(result), do: result.status == :effect_detected

  # ---------------------------------------------------------------------------
  # Summary
  # ---------------------------------------------------------------------------

  @doc """
  Summarises rows that carry `:series` and the fields of `analyse/5`.

  Windows of one series are not independent, so the interval for the false alarm
  rate resamples whole series.
  """
  def summarise(rows) do
    by_series = rows |> Enum.group_by(& &1.series) |> Map.values()

    z_rms =
      Enum.map(by_series, fn rows ->
        :math.sqrt(Enum.sum_by(rows, &(&1.final_z ** 2)) / length(rows))
      end)

    %{
      windows: length(rows),
      series: length(by_series),
      false_alarm_rate: rate(rows, :false_alarm),
      false_alarm_interval: series_interval(by_series, :false_alarm),
      daily_unadjusted_rate: rate(rows, :daily_unadjusted),
      predicted_daily_rate: Enum.sum_by(rows, & &1.predicted_daily_rate) / length(rows),
      final_only_rate: rate(rows, :final_only),
      median_z_rms: median(z_rms),
      lift_detection_rate: rate(rows, :lift_detected)
    }
  end

  @doc "Applies the stopping rules fixed in advance."
  def verdict(%{false_alarm_rate: rate, median_z_rms: z_rms}) do
    reasons =
      [
        rate > @max_false_alarm_rate && :false_alarms,
        z_rms > @max_median_z_rms && :understated_uncertainty
      ]
      |> Enum.filter(& &1)

    if reasons == [], do: :pass, else: {:fail, reasons}
  end

  @doc "Share of rows where `field` is true."
  def rate(rows, field), do: Enum.count(rows, &Map.fetch!(&1, field)) / length(rows)

  defp series_interval(by_series, field, draws \\ 4000) do
    counts =
      by_series
      |> Enum.map(fn rows -> {Enum.count(rows, &Map.fetch!(&1, field)), length(rows)} end)
      |> List.to_tuple()

    size = tuple_size(counts)

    {rates, _} =
      Enum.map_reduce(1..draws, :rand.seed_s(:exsss, 1), fn _, rand ->
        {{hits, total}, rand} =
          Enum.reduce(1..size, {{0, 0}, rand}, fn _, {{hits, total}, rand} ->
            {pick, rand} = :rand.uniform_s(size, rand)
            {hit, count} = elem(counts, pick - 1)
            {{hits + hit, total + count}, rand}
          end)

        {hits / total, rand}
      end)

    sorted = Enum.sort(rates)
    [Enum.at(sorted, round(0.025 * (draws - 1))), Enum.at(sorted, round(0.975 * (draws - 1)))]
  end

  defp median(values) do
    sorted = Enum.sort(values)
    count = length(sorted)
    (Enum.at(sorted, div(count - 1, 2)) + Enum.at(sorted, div(count, 2))) / 2
  end
end
