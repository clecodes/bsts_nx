defmodule BstsNx.EffectVerdict do
  @moduledoc """
  One answer about a change that has happened: did it work?

  > #### Experimental {: .warning}
  >
  > The error rates of these verdicts have not been confirmed on unseen data.

  Give a daily series, the date of the change and the smallest effect you care
  about. The answer is one of:

    * `:worked` — the whole range is at least the smallest effect, in the good
      direction
    * `:no_material_effect` — the whole range is smaller than it, either way
    * `:harmed` — the whole range is at least the smallest effect, in the bad
      direction
    * `:cant_tell` — neither can be said, with the reason and what data would
      settle it. A range that excludes zero still says which way, in `:direction`.

  The effect is the average change over the first 28 days, in percent of what a
  forecast from the history expected on a typical day (a ratio of geometric
  means, not of totals).

  ## Use

      plan =
        BstsNx.EffectVerdict.check(series,
          change_date: ~D[2025-06-02],
          smallest_effect: 0.10
        )

      plan.reason
      # nil when the history can support an answer

      result = BstsNx.EffectVerdict.evaluate(plan, series)
      result.verdict

  `check/2` reads only values before the change date, so you can run it on the
  eve of the change. Its data must reach to within a week of that date, and best
  to the day before: days in between count as missing. It decides whether the history is good enough and freezes
  the settings; `evaluate/2` then judges the 28 days once.

  This is one analysis of a window fixed in advance. The code cannot tell
  whether you chose the change date, the smallest effect and the ignored days
  before seeing the outcomes: you have to. Trying other settings, or waiting and
  asking again, brings back the false answers this is meant to prevent. To watch
  a running change every day, use `BstsNx.ExperimentPlanner`.

  ## When it declines before looking

  `plan.reason` is one of the following.

    * `:too_early` — the data stops more than 7 days before the change date
    * `:short_history` — starts more than 7 days short of the 454 needed, so the
      same weeks a year earlier cannot be checked
    * `:missing_history` — over 10% of those days missing or ignored, or more
      than 7 in a row
    * `:non_positive_history` — a value of zero or less
    * `:no_variation` — a constant stretch
    * `:trending_history` — past forecasts missed in the same direction
    * `:unstable_history` — on past dates, errors were more than 1.5 times what
      the model claimed
    * `:seasonal_history` — a year earlier, the forecast missed by more than the
      range allows
    * `:too_noisy` — the smallest effect could not be detected

  One series without a control often cannot resolve a small effect. On public
  daily series, a smallest effect of 10% was declined as unanswerable for nearly
  every window tried.

  The fit is a Monte Carlo estimate. The same history always gets the same
  answer, in any units, but near a boundary that answer is partly chance: in development,
  another seed changed many of the decisions made near the limit.

  The ranges are widened by what the model got wrong on eight past 28-day
  blocks. They still rest on the model, and on the change being the only unusual
  thing in those 28 days. See `bench/verdict` in the source repository for how
  they were tested.

  Each `check/2` fits the model ten times. That takes a while on the default
  backend; configuring EXLA as the defn compiler makes it several times faster.

  ## Example

      iex> series = Map.new(0..29, &{Date.add(~D[2025-01-01], &1), 100 + rem(&1, 7)})
      iex> plan = BstsNx.EffectVerdict.check(series, change_date: ~D[2025-01-31], smallest_effect: 0.10)
      iex> plan.reason
      :short_history
      iex> result = BstsNx.EffectVerdict.evaluate(plan, series)
      iex> {result.verdict, result.reason, result.effect}
      {:cant_tell, :short_history, nil}
      iex> result.settle
      "424 more days of history are needed before the change date."
  """

  alias BstsNx.{Components, ExperimentPlanner}

  @horizon 28
  @backtests 8
  # 364 days keeps the weekdays of the outcome window.
  @year 364
  # Two-sided 95% Student t with 8 degrees of freedom, one per backtest block.
  @t 2.306
  # Normal quantile for 80% power.
  @z_power 0.842
  @max_gap 7

  @settings %{
    train: 90,
    num_samples: 200,
    min_inflation: 1.0,
    max_inflation: 1.5,
    calibrate: &ExperimentPlanner.calibrate/3
  }

  defmodule Plan do
    @moduledoc """
    The frozen result of `BstsNx.EffectVerdict.check/2`.
    """

    @enforce_keys [:change_date, :smallest_effect, :good, :ignore]
    defstruct @enforce_keys ++
                [:reason, :settle, :detectable, :inflation, :backtests, :fit, :stats]

    @type t :: %__MODULE__{}
  end

  @enforce_keys [:verdict, :gate]
  defstruct [:verdict, :reason, :effect, :direction, :settle, :gate]

  @type t :: %__MODULE__{
          verdict: :worked | :no_material_effect | :harmed | :cant_tell,
          reason: atom() | nil,
          effect: %{estimate: float(), lower: float(), upper: float()} | nil,
          direction: :good | :harmful | nil,
          settle: String.t() | nil,
          gate: %{
            passed: boolean(),
            detectable: float() | nil,
            inflation: float() | nil,
            backtests: non_neg_integer() | nil
          }
        }

  @type series :: [{Date.t(), number() | nil}] | %{Date.t() => number() | nil}

  @doc """
  Judges from the history alone whether an answer will be possible.

  `series` is a list of `{date, value}` or a map from date to value, one value
  per day; `nil` or an absent date is a missing day. Values on or after the
  change date are not read.

  ## Options

    * `:change_date` — first day of the change (required)
    * `:smallest_effect` — the smallest change that matters, as a fraction:
      `0.10` is 10% (required, between 0 and 1)
    * `:good` — `:down` when a fall is the success, as for errors or churn
      (default: `:up`)
    * `:ignore` — dates to leave out, such as holidays, named in advance. At
      most 7 of them may fall in the 28 days judged.
  """
  @spec check(series(), keyword()) :: Plan.t()
  def check(series, opts), do: check_with(series, opts, [])

  # Settings that validation varies and tests replace.
  @doc false
  def check_with(series, opts, settings) do
    settings = Enum.into(settings, @settings)
    plan = plan!(opts)
    days = @year + settings.train
    start = Date.add(plan.change_date, -days)

    history =
      Map.filter(values!(series), fn {day, value} ->
        value && before?(day, plan.change_date)
      end)

    values = observed(history, plan.ignore, start, days)

    case history_problem(history, values, start, settings) do
      nil -> backtest(plan, values, settings)
      {reason, settle} -> %{plan | reason: reason, settle: settle}
    end
  end

  @doc """
  Judges the 28 days from the change date against the plan from `check/2`.

  `series` must have a value on day 28 or later, which shows that the 28 days
  are over. Values after day 28 are not used.
  """
  @spec evaluate(Plan.t(), series()) :: t()
  def evaluate(%Plan{} = plan, series) do
    gate = %{
      passed: is_nil(plan.reason),
      detectable: plan.detectable,
      inflation: plan.inflation,
      backtests: plan.backtests
    }

    result = %__MODULE__{verdict: :cant_tell, gate: gate}

    case measure(plan, series) do
      {:ok, estimate, half} ->
        {verdict, reason, direction} = decide(estimate, half, plan.smallest_effect, plan.good)

        %{
          result
          | verdict: verdict,
            reason: reason,
            direction: direction,
            effect: %{
              estimate: ratio(estimate),
              lower: ratio(estimate - half),
              upper: ratio(estimate + half)
            },
            settle: settle(reason, direction, plan)
        }

      {:error, reason, settle} ->
        %{result | reason: reason, settle: settle}
    end
  end

  # The effect in log units and the half width of its interval. A declined plan
  # reads nothing.
  @doc false
  def measure(%Plan{reason: nil} = plan, series) do
    values = values!(series)
    last = Date.add(plan.change_date, @horizon - 1)

    if Enum.any?(values, fn {day, value} -> value && not before?(day, last) end) do
      measure_outcomes(plan, values)
    else
      {:error, :too_early,
       "Day #{@horizon} of the change is #{Date.to_iso8601(last)}, " <>
         "and there is no value on or after it yet."}
    end
  end

  def measure(%Plan{reason: reason, settle: settle}, _series), do: {:error, reason, settle}

  defp measure_outcomes(plan, values) do
    days = Enum.map(0..(@horizon - 1), &Date.add(plan.change_date, &1))
    used = Enum.reject(days, &MapSet.member?(plan.ignore, &1))
    missing = Enum.count(used, &is_nil(values[&1]))
    zeros = Enum.count(used, &(is_number(values[&1]) and values[&1] <= 0))

    cond do
      missing > div(@horizon, 10) ->
        {:error, :missing_outcomes,
         "#{missing} of the #{@horizon} days are missing. Fill them from the source; " <>
           "at most #{div(@horizon, 10)} may be missing."}

      zeros > 0 ->
        harm =
          if plan.good == :up,
            do: " A fall to zero may itself be harm, so do not read this as good news.",
            else: ""

        {:error, :zeros_after_change,
         "#{zeros} days are zero or negative, which a percent change cannot describe. " <>
           "Check the source for an outage or a reporting gap." <> harm}

      true ->
        outcomes = Enum.map(days, &if(not MapSet.member?(plan.ignore, &1), do: values[&1]))
        {estimate, sd} = forecast_error(plan.fit, outcomes)
        {:ok, estimate, @t * plan.inflation * sd}
    end
  end

  @doc false
  def decide(estimate, half, smallest_effect, good) do
    {lower, upper} = {estimate - half, estimate + half}
    {bottom, top} = band(smallest_effect)

    direction =
      cond do
        lower > 0.0 -> if(good == :up, do: :good, else: :harmful)
        upper < 0.0 -> if(good == :down, do: :good, else: :harmful)
        true -> nil
      end

    cond do
      lower > bottom and upper < top -> {:no_material_effect, nil, direction}
      lower >= top or upper <= bottom -> {material(direction), nil, direction}
      direction -> {:cant_tell, :size_uncertain, direction}
      true -> {:cant_tell, :inconclusive, nil}
    end
  end

  # The model: a drifting level and a weekly pattern, with weak priors that
  # expect day-to-day drift to be small next to the noise. `values` are
  # standardised, with nil for missing days.
  @doc false
  def model(values) do
    noise = [prior_shape: 1.0, obs_var: 0.5]

    level =
      Components.local_level_spec(
        noise ++
          [
            initial_state: Enum.find(values, &is_number/1),
            initial_cov: 1.0,
            process_var: 0.01,
            prior_scale: 0.01
          ]
      )

    weekly =
      Components.seasonal_spec(
        7,
        noise ++ [initial_cov: 1.0, process_var: 0.001, prior_scale: 0.001]
      )

    # Only the first spec sets the observation noise; matching them says so.
    observation = Map.take(level, [:obs_var, :obs_prior_shape, :obs_prior_scale])
    %{Components.compose_specs(level, struct!(weekly, observation)) | obs_prior_scale: 0.1}
  end

  # ---------------------------------------------------------------------------
  # Gate
  # ---------------------------------------------------------------------------

  # Why the history cannot be analysed at all, before any model is fitted.
  defp history_problem(history, values, start, settings) do
    days = tuple_size(values)
    list = Tuple.to_list(values)
    missing = Enum.count(list, &is_nil/1)
    gap = list |> Enum.chunk_by(&is_nil/1) |> Enum.filter(&match?([nil | _], &1))
    longest = gap |> Enum.map(&length/1) |> Enum.max(fn -> 0 end)
    first = history |> Map.keys() |> Enum.min(Date, fn -> nil end)
    last = history |> Map.keys() |> Enum.max(Date, fn -> nil end)
    unseen = if last, do: Date.diff(start, last) + days - 1, else: 0

    cond do
      is_nil(first) or Date.diff(first, start) > @max_gap ->
        short = if first, do: Date.diff(first, start), else: days
        {:short_history, "#{short} more days of history are needed before the change date."}

      unseen > @max_gap ->
        {:too_early,
         "The data stops #{unseen} days short of the change. Run this again when it " <>
           "reaches the day before."}

      missing * 10 > days or longest > @max_gap ->
        {:missing_history,
         "#{missing} of the last #{days} days are missing or ignored, the longest run " <>
           "#{longest}. Fill the gaps from the source: at most 10% and #{@max_gap} in a row."}

      Enum.any?(list, &(is_number(&1) and &1 <= 0)) ->
        {:non_positive_history,
         "A percent change needs positive values. Use a series without zeros, such as " <>
           "a weekly total moved to each day, or a different measure."}

      Enum.any?(origins(days), &constant?(slice(values, &1 - settings.train, settings.train))) ->
        {:no_variation, "A stretch of the history never changes. Check the source."}

      true ->
        nil
    end
  end

  # Positions in the history where a forecast starts: the change date, the
  # backtest blocks before it, and the same days a year earlier.
  defp origins(days) do
    Enum.map(0..@backtests, &(days - &1 * @horizon)) ++ [days - @year]
  end

  defp constant?(values) do
    # Compared as logs, which is what the model sees.
    logs = for value <- values, value, do: :math.log(value)
    Enum.min(logs) == Enum.max(logs)
  end

  defp backtest(plan, values, settings) do
    days = tuple_size(values)
    [change | past] = origins(days)

    errors =
      Enum.map(past, fn origin ->
        fit = fit(slice(values, origin - settings.train, settings.train), settings)
        forecast_error(fit, slice(values, origin, @horizon))
      end)

    {blocks, [{year_error, year_sd}]} = Enum.split(errors, @backtests)
    fit = fit(slice(values, change - settings.train, settings.train), settings)

    # The days to be judged do not exist yet. Only the standard deviation of
    # this forecast is used, and it does not depend on the values.
    future =
      Enum.map(0..(@horizon - 1), fn i ->
        if not MapSet.member?(plan.ignore, Date.add(plan.change_date, i)), do: 1.0
      end)

    {_, sd} = forecast_error(fit, future)

    stats = %{
      errors: Enum.map(blocks, &elem(&1, 0)),
      scores: Enum.map(blocks, fn {error, sd} -> error / sd end),
      year_score: year_error / year_sd,
      sd: sd
    }

    judge(%{plan | fit: fit, stats: stats, backtests: @backtests}, settings)
  end

  # Applies the history rules to the backtest results. Validation calls it again
  # with other smallest effects, which needs no new fits.
  @doc false
  def judge(%Plan{stats: stats} = plan, settings) do
    settings = Enum.into(settings, @settings)
    rms = :math.sqrt(Enum.sum_by(stats.scores, &(&1 * &1)) / @backtests)
    inflation = max(settings.min_inflation, rms)
    needed = (@t + @z_power) * inflation * stats.sd
    {_, top} = band(plan.smallest_effect)
    drift = Enum.sum(stats.errors) / @backtests
    drift_score = Enum.sum(stats.scores) / :math.sqrt(@backtests)

    trending =
      {:trending_history,
       "Past forecasts were off in the same direction by #{percent(drift)} on " <>
         "average, so a trend may be mistaken for an effect. Compare with a " <>
         "concurrent holdout."}

    {reason, settle} =
      cond do
        abs(drift_score) > @t * inflation ->
          trending

        rms > settings.max_inflation ->
          {:unstable_history,
           "On past dates the model's errors were #{Float.round(rms, 1)} times what it " <>
             "claimed. Use a steadier series, or compare with a concurrent holdout."}

        abs(stats.year_score) > @t * inflation ->
          {:seasonal_history,
           "A year earlier these weeks did not follow the forecast, so a yearly pattern " <>
             "may be mistaken for an effect. Compare with a concurrent holdout."}

        needed > top ->
          {:too_noisy,
           "This history could reliably detect a rise of about #{percent(needed)} or a " <>
             "fall of about #{percent(-needed)}; you said " <>
             "#{percent(:math.log(1.0 + plan.smallest_effect))} either way matters. Use a less " <>
             "noisy series, a concurrent holdout, or a separately planned longer test."}

        # After the noise test: on a noisy history a large average miss is noise.
        abs(drift) > top / 4 ->
          trending

        true ->
          {nil, nil}
      end

    %{plan | reason: reason, settle: settle, detectable: ratio(needed), inflation: inflation}
  end

  # ---------------------------------------------------------------------------
  # Model
  # ---------------------------------------------------------------------------

  # Fits to the log of the training days, in units of their own mean and sd.
  defp fit(train, settings) do
    logs = for value <- train, value, do: :math.log(value)
    count = length(logs)
    mean = Enum.sum(logs) / count
    scale = :math.sqrt(Enum.sum_by(logs, &((&1 - mean) ** 2)) / (count - 1))
    standard = Enum.map(train, &(&1 && (:math.log(&1) - mean) / scale))

    spec =
      settings.calibrate.(standard, model(standard),
        num_samples: settings.num_samples,
        # Fixed, so that neither units nor integers against floats change the
        # answer.
        seed: 0,
        ignore: missing_positions(standard, 0)
      )

    %{spec: spec, values: standard, mean: mean, scale: scale}
  end

  # Mean of actual minus forecast over the days that have a value, and the
  # model's standard deviation for it, both in log units.
  defp forecast_error(fit, outcomes) do
    history = Enum.map(fit.values, &(&1 || 0.0))
    ignore = missing_positions(fit.values, 0) ++ missing_positions(outcomes, length(history))

    actual =
      Enum.map(outcomes, fn
        nil -> 0.0
        value -> (:math.log(value) - fit.mean) / fit.scale
      end)

    %{effect: effect, sd: sd, counted: counted} =
      ExperimentPlanner.forecast_effect(history, actual, fit.spec, ignore)

    {effect / counted * fit.scale, sd / counted * fit.scale}
  end

  defp missing_positions(values, offset) do
    for {nil, position} <- Enum.with_index(values, offset + 1), do: position
  end

  # ---------------------------------------------------------------------------
  # Helpers
  # ---------------------------------------------------------------------------

  defp observed(history, ignore, start, days) do
    0..(days - 1)
    |> Enum.map(fn i ->
      day = Date.add(start, i)
      if not MapSet.member?(ignore, day), do: history[day]
    end)
    |> List.to_tuple()
  end

  defp slice(values, from, count), do: Enum.map(from..(from + count - 1), &at(values, &1))

  # Positions past the history are the days not yet observed.
  defp at(values, i), do: if(i < tuple_size(values), do: elem(values, i))

  defp band(smallest), do: {:math.log(1.0 - smallest), :math.log(1.0 + smallest)}
  defp material(:good), do: :worked
  defp material(:harmful), do: :harmed
  # Capped, because an absurd backtest error would overflow.
  defp ratio(log), do: :math.exp(min(log, 50.0)) - 1.0
  defp percent(log), do: "#{Float.round(100.0 * ratio(log), 1)}%"
  defp before?(day, other), do: Date.compare(day, other) == :lt

  defp settle(:size_uncertain, direction, _plan) do
    lead =
      if direction == :harmful,
        do: "The change probably did harm, but how much is unclear. ",
        else: "The change probably helped, but whether by enough is unclear. "

    lead <> new_test()
  end

  defp settle(:inconclusive, _direction, _plan),
    do: "The range covers both no effect and an effect that would matter. " <> new_test()

  defp settle(nil, _direction, _plan), do: nil

  defp new_test do
    "A separately planned test or a new holdout with a narrower range would settle it. " <>
      "Waiting longer and asking this again would not be the same analysis."
  end

  defp plan!(opts) do
    case Keyword.keys(opts) -- [:change_date, :smallest_effect, :good, :ignore] do
      [] -> :ok
      unknown -> raise ArgumentError, "unknown options: #{inspect(unknown)}"
    end

    change_date = opts[:change_date]
    smallest = opts[:smallest_effect]
    good = Keyword.get(opts, :good, :up)
    ignore = Keyword.get(opts, :ignore, [])

    unless match?(%Date{}, change_date) do
      raise ArgumentError, ":change_date must be a Date, got: #{inspect(change_date)}"
    end

    unless is_number(smallest) and smallest > 0 and smallest < 1 do
      raise ArgumentError, ":smallest_effect must be between 0 and 1, got: #{inspect(smallest)}"
    end

    unless good in [:up, :down] do
      raise ArgumentError, ":good must be :up or :down, got: #{inspect(good)}"
    end

    unless is_list(ignore) and Enum.all?(ignore, &match?(%Date{}, &1)) do
      raise ArgumentError, ":ignore must be a list of dates, got: #{inspect(ignore)}"
    end

    ignore = MapSet.new(ignore)

    if Enum.count(ignore, &(Date.diff(&1, change_date) in 0..(@horizon - 1))) > @max_gap do
      raise ArgumentError, "at most #{@max_gap} of the #{@horizon} days judged may be ignored"
    end

    %Plan{change_date: change_date, smallest_effect: smallest, good: good, ignore: ignore}
  end

  defp values!(series) when is_map(series) or is_list(series) do
    Enum.reduce(series, %{}, fn
      {%Date{} = day, value}, acc when is_number(value) or is_nil(value) ->
        if Map.has_key?(acc, day), do: raise(ArgumentError, "#{day} appears more than once")
        Map.put(acc, day, value)

      other, _ ->
        raise ArgumentError, "series entries must be {Date, number or nil}: #{inspect(other)}"
    end)
  end

  defp values!(other) do
    raise ArgumentError, "series must be a list or map of dates to values, got: #{inspect(other)}"
  end
end
