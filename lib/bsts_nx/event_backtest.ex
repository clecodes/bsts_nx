defmodule BstsNx.EventBacktest do
  @moduledoc """
  Replay past event forecasts, and correct ranges that are too narrow or too wide.

    * `run/3` — forecasts each past event with `BstsNx.EventForecast`, using only
      events that were already over when the forecast would have been made.
    * `range_scale/2` — how much to stretch ranges so that they would have held as
      often as promised.
    * `check_ranges/2` — whether that correction would have worked, stretching each
      range using only results known at the time.

  ## Use

      results = BstsNx.EventBacktest.run(events, settings, lead: 28)
      check = BstsNx.EventBacktest.check_ranges(results, alpha: 0.2)
      {check.uncorrected.held, check.corrected.held}

      scale = BstsNx.EventBacktest.range_scale(results, alpha: 0.2) || 1.0
      BstsNx.EventForecast.forecast(history, event, settings ++ [alpha: 0.2, range_scale: scale])

  `range_scale/2` and `check_ranges/2` accept forecasts from any source. If your
  estimate goes through steps outside `EventForecast`, pass the final forecasts, so
  that the errors of every step are counted.

  ## Method

  Each miss is measured in standard deviations of its own forecast. The corrected
  half-width is the size of miss that the wanted share of past forecasts stayed
  within, counting one extra unseen miss (split conformal prediction). No bell curve
  is assumed, so 80% and 95% ranges can need different scales.

  ## What to know before relying on it

    * The correction assumes future misses look like past ones. It cannot foresee a
      kind of event that has not happened before.
    * Learn a scale from forecasts made as far ahead as the ones it will be used on.
      Misses a day ahead are usually smaller than misses a month ahead.
    * A scale belongs to one `:alpha`.
    * Several results from one event, or from one day, tend to miss together. They
      count as less evidence than their number suggests.
    * It changes the width only. An estimate that is always too low stays too low;
      compare `:below` with `:above`.
  """

  alias BstsNx.EventForecast
  alias BstsNx.Utils
  alias BstsNx.Validation

  @type time :: number() | Date.t()

  @typedoc "A finished forecast. `check_ranges/2` also needs `:time` and `:cutoff`."
  @type result :: %{
          required(:value) => number(),
          required(:mean) => number(),
          required(:variance) => number(),
          optional(:time) => time(),
          optional(:cutoff) => time(),
          optional(term()) => term()
        }

  @typedoc """
  How a set of ranges did. `:held`, `:below` and `:above` are shares of events, where
  `:below` means the value fell under the range. `:width` is the median width.
  """
  @type summary :: %{held: float(), below: float(), above: float(), width: float()}

  @type check :: %{
          count: non_neg_integer(),
          uncorrected: summary() | nil,
          corrected: summary() | nil
        }

  @doc """
  Forecasts past events as if each had not happened yet.

  Events are as for `BstsNx.EventForecast.forecast/3`, in any order, each with a
  `:time` (a number or a `Date`) and an optional `:series`. An event at time `t` is
  forecast from the events of its own series at or before `t - lead`.

  `settings` are the options for `forecast/3`. Pass a function to work them out for
  each forecast. It receives the event without its value, and the cutoff. Anything
  learned from data, such as label effects, should use only events up to the cutoff,
  or the replay will look better than real use:

      fn _event, cutoff ->
        known = Enum.filter(events, &(&1.time <= cutoff))
        [label_effects: EventForecast.learn_label_effects(known).effects] ++ settings
      end

  That is for numeric times. For dates, use `Date.compare(&1.time, cutoff) != :gt`:
  `<=` does not put dates in order.

  Learning again for every event is slow. Learning once a month, from events before
  that month's first cutoff, is usually enough.

  ## Options

    * `:lead` - how long before the event the forecast is made, in the units of
      `:time`, or days for a `Date` (required)
    * `:from` - forecast only events at or after this time. Earlier ones are still
      used as history.
    * `:min_history` - skip events with fewer measured past events than this (default
      `1`)
    * `:max_history` - use only this many of the latest past events

  Events without a value are not forecast. Returns the forecast events oldest first,
  each with its `:cutoff` and the fields returned by `forecast/3` added.

  ## Examples

      iex> events = for {v, t} <- Enum.with_index([10.0, 12.0, 11.0, 30.0]), do: %{time: t, value: v}
      iex> settings = [obs_var: 1.0, process_var: 0.0, level_var: 1.0e6]
      iex> [_, last] = BstsNx.EventBacktest.run(events, settings, lead: 2)
      iex> {last.time, last.cutoff, last.history_count, Float.round(last.mean, 3)}
      {3, 1, 2, 11.0}
  """
  @spec run([map()], keyword() | (map(), time() -> keyword()), keyword()) :: [map()]
  def run(events, settings, opts)
      when is_list(events) and (is_list(settings) or is_function(settings, 2)) and is_list(opts) do
    validate_options!(opts, [:lead, :from, :min_history, :max_history])
    lead = lead!(Keyword.get(opts, :lead))
    from = Keyword.get(opts, :from)
    min_history = count!(Keyword.get(opts, :min_history, 1), ":min_history")
    max_history = opts[:max_history] && count!(opts[:max_history], ":max_history")
    kind = same_kind!(for({e, i} <- Enum.with_index(events, 1), do: time!(e, :time, i)), from)

    if kind == :date and not is_integer(lead) do
      raise ArgumentError, ":lead must be a whole number of days, got: #{inspect(lead)}"
    end

    settings = if is_list(settings), do: fn _, _ -> settings end, else: settings
    first = from && order(from)

    events
    |> Enum.group_by(&Map.get(&1, :series))
    |> Enum.flat_map(fn {_, series} ->
      series = Enum.sort_by(series, &order(&1.time))

      for %{value: value} = event when value != nil <- series,
          first == nil or order(event.time) >= first,
          cutoff = before(event.time, lead),
          past = Enum.take_while(series, &(order(&1.time) <= order(cutoff))),
          past = if(max_history, do: Enum.take(past, -max_history), else: past),
          Enum.count(past, &(Map.get(&1, :value) != nil)) >= min_history do
        unseen = Map.delete(event, :value)

        event
        |> Map.merge(EventForecast.forecast(past, unseen, settings.(unseen, cutoff)))
        |> Map.put(:cutoff, cutoff)
      end
    end)
    |> Enum.sort_by(&order(&1.time))
  end

  @doc """
  The number to multiply ranges by so they would have held as often as promised.

  Pass it to `BstsNx.EventForecast.forecast/3` as `:range_scale`, with the same
  `:alpha`. Above 1 means past ranges were too narrow.

  Returns `nil` when there are too few results to tell. That is fewer than
  `:min_count`, or too few for `:alpha`: a 95% range needs at least 19.

  ## Options

    * `:alpha` - the range covers `1 - alpha` (default `0.05`)
    * `:min_count` - fewest results to learn from (default `30`)

  ## Examples

      iex> results = for miss <- 1..99, do: %{value: miss / 10, mean: 0.0, variance: 4.0}
      iex> scale = BstsNx.EventBacktest.range_scale(results, alpha: 0.2)
      iex> Float.round(scale * 1.2816 * 2.0, 2)
      8.0
  """
  @spec range_scale([result()], keyword()) :: float() | nil
  def range_scale(results, opts \\ []) when is_list(results) and is_list(opts) do
    validate_options!(opts, [:alpha, :min_count])
    {alpha, min_count} = level!(opts)
    misses = for {r, i} <- Enum.with_index(results, 1), do: miss!(r, i)
    limit = limit(Enum.sort(misses), length(misses), alpha, min_count)
    limit && limit / Utils.z_score(alpha)
  end

  @doc """
  Checks the correction of `range_scale/2` on the results it was learned from, fairly.

  Each range is corrected using only results whose `:time` is at or before its own
  `:cutoff`, as in real use. The first events have too few earlier results to learn
  from. They are left out of both summaries, so the two compare the same events.

  ## Options

    * `:alpha`, `:min_count` - as for `range_scale/2`
    * `:group` - a function of a result. Each group gets its own correction, or the
      one from all results while its own are too few.
    * `:from` - check only events at or after this time. Earlier ones are still learned
      from.

  Returns `:count`, and the `:uncorrected` and `:corrected` summaries: the shares
  that `:held` or fell `:below` or `:above` the range, and the median `:width`. The
  summaries are `nil` when no event could be corrected. `:by_group` has the same for
  each group.
  """
  @spec check_ranges([result()], keyword()) :: %{
          count: non_neg_integer(),
          uncorrected: summary() | nil,
          corrected: summary() | nil,
          by_group: %{optional(term()) => check()}
        }
  def check_ranges(results, opts \\ []) when is_list(results) and is_list(opts) do
    validate_options!(opts, [:alpha, :min_count, :group, :from])
    {alpha, min_count} = level!(opts)
    from = Keyword.get(opts, :from)
    group = Keyword.get(opts, :group, fn _ -> :all end)

    if not is_function(group, 1) do
      raise ArgumentError, ":group must be a function of one result, got: #{inspect(group)}"
    end

    rows =
      for {r, i} <- Enum.with_index(results, 1) do
        %{
          group: group.(r),
          miss: miss!(r, i),
          side: r.value - r.mean,
          sd: :math.sqrt(r.variance),
          time: time!(r, :time, i),
          cutoff: time!(r, :cutoff, i)
        }
      end

    same_kind!(Enum.flat_map(rows, &[&1.time, &1.cutoff]), from)
    rows = Enum.map(rows, &%{&1 | time: order(&1.time), cutoff: order(&1.cutoff)})
    checked = if from, do: Enum.filter(rows, &(&1.time >= order(from))), else: rows
    known = Enum.group_by(rows, & &1.group)
    groups = Enum.group_by(checked, & &1.group)

    own =
      Map.new(groups, fn {key, rows} -> {key, limits(known[key], rows, alpha, min_count)} end)

    short = Enum.filter(checked, &(own[&1.group][&1.cutoff] == nil))
    pooled = limits(rows, short, alpha, min_count)

    corrected =
      for r <- checked, limit = own[r.group][r.cutoff] || pooled[r.cutoff], do: {r, limit}

    by_group = Enum.group_by(corrected, fn {r, _} -> r.group end)

    corrected
    |> check(alpha)
    |> Map.put(
      :by_group,
      Map.new(groups, fn {key, _} -> {key, check(Map.get(by_group, key, []), alpha)} end)
    )
  end

  # For each cutoff in `wanted`, the limit learned from the rows known by then.
  defp limits(rows, wanted, alpha, min_count) do
    sorted = rows |> Enum.map(&{&1.miss, &1.time}) |> Enum.sort()

    for cutoff <- wanted |> Enum.map(& &1.cutoff) |> Enum.uniq(), into: %{} do
      known = for {miss, time} <- sorted, time <= cutoff, do: miss
      {cutoff, limit(known, length(known), alpha, min_count)}
    end
  end

  defp limit(sorted, n, alpha, min_count) do
    # The small amount removed keeps rounding, as in 100 * (1 - 0.2), from adding a rank.
    rank = ceil((n + 1) * (1 - alpha) - 1.0e-9)
    if n >= min_count and rank <= n, do: Enum.at(sorted, max(rank, 1) - 1)
  end

  defp check([], _alpha), do: %{count: 0, uncorrected: nil, corrected: nil}

  defp check(rows, alpha) do
    z = Utils.z_score(alpha)

    %{
      count: length(rows),
      uncorrected: summary(for {r, _} <- rows, do: {r, z}),
      corrected: summary(rows)
    }
  end

  defp summary(rows) do
    n = length(rows)
    missed = Enum.filter(rows, fn {r, limit} -> r.miss > limit end)
    below = Enum.count(missed, fn {r, _} -> r.side < 0 end)

    %{
      held: (n - length(missed)) / n,
      below: below / n,
      above: (length(missed) - below) / n,
      width: median(for {r, limit} <- rows, do: 2 * limit * r.sd)
    }
  end

  defp miss!(%{value: value, mean: mean, variance: variance}, _index)
       when is_number(value) and is_number(mean) and is_number(variance) and variance > 0 do
    abs(value - mean) / :math.sqrt(variance)
  end

  defp miss!(other, index) do
    raise ArgumentError,
          "result #{index} needs a number for :value and :mean and a :variance above zero, " <>
            "got: #{inspect(other)}"
  end

  defp level!(opts) do
    alpha = Keyword.get(opts, :alpha, 0.05)
    Validation.validate_alpha!(alpha)
    {alpha, count!(Keyword.get(opts, :min_count, 30), ":min_count")}
  end

  defp time!(item, key, index) do
    case item do
      %{^key => %Date{} = date} ->
        date

      %{^key => time} when is_number(time) ->
        time

      _ ->
        raise ArgumentError,
              "item #{index} needs a #{inspect(key)} that is a number or a Date, " <>
                "got: #{inspect(item)}"
    end
  end

  defp same_kind!(times, from) do
    times = if from == nil, do: times, else: [time!(%{from: from}, :from, 1) | times]

    case times |> Enum.map(&if(is_number(&1), do: :number, else: :date)) |> Enum.uniq() do
      [_, _] -> raise ArgumentError, "times must be all numbers or all dates"
      [kind] -> kind
      [] -> :number
    end
  end

  defp order(%Date{} = date), do: Date.to_gregorian_days(date)
  defp order(time), do: time

  defp before(%Date{} = date, lead), do: Date.add(date, -lead)
  defp before(time, lead), do: time - lead

  defp lead!(lead) when is_number(lead) and lead > 0, do: lead

  defp lead!(other) do
    raise ArgumentError, ":lead must be a number above zero, got: #{inspect(other)}"
  end

  defp count!(n, _name) when is_integer(n) and n >= 0, do: n

  defp count!(other, name) do
    raise ArgumentError, "#{name} must be a whole number, zero or more, got: #{inspect(other)}"
  end

  defp validate_options!(opts, allowed) do
    case Keyword.keys(opts) -- allowed do
      [] -> :ok
      unknown -> raise ArgumentError, "unknown options: #{inspect(unknown)}"
    end
  end

  defp median(values) do
    sorted = Enum.sort(values)
    n = length(sorted)
    mid = div(n, 2)

    if rem(n, 2) == 1,
      do: Enum.at(sorted, mid),
      else: (Enum.at(sorted, mid - 1) + Enum.at(sorted, mid)) / 2
  end
end
