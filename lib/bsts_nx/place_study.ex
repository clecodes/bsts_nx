defmodule BstsNx.PlaceStudy do
  @moduledoc """
  What could a change made at some places, and not at others, show?

  For daily data from several similar places (stores, schools, stations). Some
  will get the change; the rest are the comparison.

    * `plan/2` — before the change: the smallest effect the data could detect
      after 2, 4 or 8 weeks
    * `estimate/2` — after it: the estimated effect and its 95% range

  There is no verdict. A single analysis can rarely answer yes or no about a
  small effect; what it can do is say how large the effect plausibly is.

  ## Use

      # %{"north" => %{~D[2024-01-01] => 412, ...}, "south" => ...}
      BstsNx.PlaceStudy.plan(places, changed: ["north", "south"])
      # [%{weeks: 2, detectable_rise: 0.14, ...}, ...]

      BstsNx.PlaceStudy.estimate(places,
        changed: ["north", "south"],
        change_date: ~D[2026-03-02],
        weeks: 4
      )
      # %{effect: 0.06, lower: -0.02, upper: 0.15, ...}

  To compare designs, call `plan/2` once for each set of places you could change.
  Which places they are matters as much as how many: a noisy place can make a
  larger group worse.

  ## Method

  Each changed place is compared with a weighted average of the comparison
  places. The weights are zero or more, sum to one and are fitted to the 182 days
  before the change. The effect is how far the gap between the two moves from its
  level on the same weekdays over the previous 91 days, averaged over the days and
  the changed places. Everything is in logs, so effects are percentages.

  The uncertainty comes from the past: the same calculation is repeated as if the
  change had happened in each earlier week, when nothing did. Groups of unchanged
  places are treated the same way, and their typical error is blended in, because
  a group that happens to have been calm is usually less calm later.

  ## How well it holds up

  Tested once, under rules fixed in advance, on data it had not seen and where
  nothing was changed: Melbourne street counters and New York subway stations. The
  95% ranges held 97.6% and 96.3% of the time, and an effect of the size `plan/2`
  promises would have been detected 82% of the time in both. The median promise was
  22% and 9%. Other kinds of data may behave differently.

  ## What it assumes

    * The change does not affect the comparison places.
    * Nothing else happens to the changed places at the same time.
    * The future is about as noisy as the past you supply. Known one-off events
      in the history count as noise.
    * The places, the date and the number of weeks were chosen before looking at
      the results. Trying several and keeping the best one breaks the range.

  Values of zero or less have no logarithm and count as missing days.

  ## Regular closing days

  A changed place may be closed on one or two weekdays, such as every Sunday. A
  weekday counts as closed when the place has a value on no more than a quarter of
  them in the 182 days before the period being judged. Those weekdays are then left
  out for that place, even if it opens on a few of them, and the effect is for the
  days it is normally open. Comparison places are used when they are open on those
  same days; one that is closed on a day the changed place is open is left out.
  When every place is open all week, this rule changes nothing.

  This was tested once too, on Chicago bus routes that run Monday to Friday and
  Austin parking zones that charge Monday to Saturday. The 95% ranges held 93.7% and
  94.8% of the time, and effects of the promised size would have been detected 80.3%
  and 78.8% of the time. Places with different closing days were not in that test.
  """

  @fit 182
  @base 91
  @history 455
  # A weekday is a closing day when a place has values on at most this many of the
  # 26 in the fitting days. A place closed on more than two weekdays is not daily data.
  @closed_at_most 6
  @fewest_open 5
  @weeks [2, 4, 8]
  # Weight of the unchanged groups, in units of independent past periods.
  @blend 4
  # Fewest comparison places left when an unchanged group takes its turn.
  @min_comparisons 3
  @min_periods 4
  @z_power 0.8416212335729143

  # Two-sided 95% Student t quantiles for 4 to 30 degrees of freedom.
  @t {2.776, 2.571, 2.447, 2.365, 2.306, 2.262, 2.228, 2.201, 2.179, 2.160, 2.145, 2.131, 2.120,
      2.110, 2.101, 2.093, 2.086, 2.080, 2.074, 2.069, 2.064, 2.060, 2.056, 2.052, 2.048, 2.045,
      2.042}

  @type places :: %{String.t() => %{Date.t() => number() | nil}}

  @type plan_row :: %{
          weeks: pos_integer(),
          detectable_rise: float() | nil,
          detectable_fall: float() | nil,
          range: {float(), float()} | nil,
          past_periods: non_neg_integer(),
          reason: String.t() | nil
        }

  @type estimate :: %{
          weeks: pos_integer(),
          effect: float() | nil,
          lower: float() | nil,
          upper: float() | nil,
          detectable_rise: float() | nil,
          detectable_fall: float() | nil,
          past_periods: non_neg_integer(),
          reason: String.t() | nil
        }

  @doc """
  The smallest effect each length of study could detect, from past data alone.

  Returns one row for each number of weeks:

    * `:detectable_rise`, `:detectable_fall` — an effect of this size would give a
      95% range entirely on its own side of zero about 80% of the time. `0.12` is 12%.
    * `:range` — the 95% range to expect if the change does nothing
    * `:past_periods` — how many separate past periods of that length it rests on
    * `:reason` — why there is no answer, when the other values are `nil`

  ## Options

    * `:changed` — names of the places that would get the change (required). All
      other places are the comparison, and there must be at least three more of
      them than changed places.
    * `:change_date` — when it would start. Data from this date on has no effect.
      Defaults to the day after the last date in the data.
    * `:weeks` — list of study lengths, from 1 to 12 (default: `[2, 4, 8]`)
  """
  @spec plan(places(), keyword()) :: [plan_row()]
  def plan(places, opts) do
    validate_keys!(opts, [:changed, :change_date, :weeks])
    study = study!(places, opts)
    weeks = Keyword.get(opts, :weeks, @weeks)

    unless is_list(weeks) and weeks != [] do
      raise ArgumentError, ":weeks must be a non-empty list, got: #{inspect(weeks)}"
    end

    Enum.each(weeks, &week!/1)
    history = history(study, weeks)

    Enum.map(weeks, fn week ->
      case spread(study, history, week) do
        {:ok, sd, periods} ->
          half = t(periods) * sd

          Map.merge(
            %{
              weeks: week,
              range: {ratio(-half), ratio(half)},
              past_periods: periods,
              reason: nil
            },
            detectable(sd, periods)
          )

        {:error, periods, reason} ->
          %{
            weeks: week,
            range: nil,
            detectable_rise: nil,
            detectable_fall: nil,
            past_periods: periods,
            reason: reason
          }
      end
    end)
  end

  @doc """
  The estimated effect and its 95% range over the first `:weeks` weeks.

  `:effect`, `:lower` and `:upper` are fractions: `0.06` is a 6% rise. When there
  is no estimate they are `nil` and `:reason` says why. The range uses only errors
  from before the change, so `:detectable_rise` and `:detectable_fall` are what
  `plan/2` gives for the same date.

  ## Options

    * `:changed` — names of the places that got the change (required)
    * `:change_date` — the first day of the change (required)
    * `:weeks` — how many weeks to judge, from 1 to 12 (default: 4)
  """
  @spec estimate(places(), keyword()) :: estimate()
  def estimate(places, opts) do
    validate_keys!(opts, [:changed, :change_date, :weeks])

    unless Keyword.has_key?(opts, :change_date) do
      raise ArgumentError, ":change_date is required"
    end

    week = Keyword.get(opts, :weeks, 4)
    week!(week)
    study = study!(places, opts)
    empty = %{weeks: week, effect: nil, lower: nil, upper: nil}
    empty = Map.merge(empty, %{detectable_rise: nil, detectable_fall: nil})

    with {:ok, sd, periods} <- spread(study, history(study, [week]), week),
         {:ok, error} <- outcome(study, week, periods) do
      half = t(periods) * sd

      Map.merge(
        %{
          weeks: week,
          effect: ratio(error),
          lower: ratio(error - half),
          upper: ratio(error + half),
          past_periods: periods,
          reason: nil
        },
        detectable(sd, periods)
      )
    else
      {:error, periods, reason} -> Map.merge(empty, %{past_periods: periods, reason: reason})
    end
  end

  # ---------------------------------------------------------------------------
  # Study
  # ---------------------------------------------------------------------------

  defp outcome(study, week, periods) do
    finish = study.at + 7 * week
    absent = study.length..(finish - 1)//1

    if not Enum.all?(study.changed, &closed_on?(&1, study.at, absent)) do
      last = Date.add(study.first, finish - 1)
      {:error, periods, "The data must reach #{last}, the last day of week #{week}."}
    else
      [changed, others] =
        for places <- [study.changed, study.others], do: Enum.map(places, &pad(&1, finish))

      case group_errors(changed, others, study.at, [week]) do
        [nil] ->
          {:error, periods, "Too many days are missing near the change, or after it."}

        [error] ->
          {:ok, error}
      end
    end
  end

  # The data may stop short of the last day when only closing days are left.
  defp closed_on?(place, at, days) do
    open = place |> slice(at - @fit, @fit) |> open_weekdays()
    Enum.all?(days, &(rem(&1 - at + @fit, 7) not in open))
  end

  defp pad(place, length) do
    List.to_tuple(Tuple.to_list(place) ++ List.duplicate(nil, max(length - tuple_size(place), 0)))
  end

  # Errors at every earlier weekly start, for the changed group and for each
  # unchanged group: a list of `{start, [groups x weeks]}`.
  defp history(study, weeks) do
    shortest = 7 * Enum.min(weeks)

    (study.at - shortest)..@fit//-7
    |> Task.async_stream(
      fn start ->
        usable = Enum.map(weeks, &(start + 7 * &1 <= study.at))

        groups =
          for {group, others} <- [{study.changed, study.others} | study.placebos] do
            group
            |> group_errors(others, start, weeks)
            |> Enum.zip_with(usable, fn error, ok -> if ok, do: error end)
          end

        Map.new(Enum.with_index(weeks), fn {week, i} ->
          {week, Enum.map(groups, &Enum.at(&1, i))}
        end)
      end,
      timeout: :infinity
    )
    |> Enum.map(fn {:ok, errors} -> errors end)
  end

  defp spread(study, history, week) do
    [changed | placebos] = history |> Enum.map(& &1[week]) |> Enum.zip_with(& &1) |> groups()
    pool(changed, placebos, week, study.at)
  end

  defp groups([]), do: [[]]
  defp groups(lists), do: lists

  # The standard deviation of an effect over `week` weeks, from past errors.
  # Validation calls it with errors it has already computed.
  @doc false
  def pool(changed, placebos, week, history_days) do
    {square, periods} = mean_square(changed, week)
    typical = for errors <- placebos, {s, n} = mean_square(errors, week), n >= @min_periods, do: s

    cond do
      history_days < @history ->
        {:error, periods, "#{@history - history_days} more days of history are needed."}

      periods < @min_periods ->
        {:error, periods,
         "Too few usable past periods of #{week} weeks. Add history, fill gaps, or compare " <>
           "with places open on the same weekdays."}

      typical == [] ->
        {:error, periods, "The comparison places have too many missing days."}

      true ->
        blended = (periods * square + @blend * median(typical)) / (periods + @blend)
        {:ok, :math.sqrt(blended), periods}
    end
  end

  # Starts are a week apart, so periods of several weeks overlap. The second
  # value counts the separate ones.
  defp mean_square(errors, week) do
    case Enum.reject(errors, &is_nil/1) do
      [] -> {nil, 0}
      seen -> {Enum.sum_by(seen, &(&1 * &1)) / length(seen), div(length(seen) - 1, week) + 1}
    end
  end

  # Mean error over the group at one start, for each number of weeks; nil when
  # under 80% of the group has one.
  @doc false
  def group_errors(group, others, start, weeks) do
    group
    |> Enum.map(&place_errors(&1, others, start, weeks))
    |> Enum.zip_with(fn errors ->
      seen = Enum.reject(errors, &is_nil/1)
      if 5 * length(seen) >= 4 * length(group), do: Enum.sum(seen) / length(seen)
    end)
  end

  # ---------------------------------------------------------------------------
  # One place at one start day
  # ---------------------------------------------------------------------------

  # Everything is counted in days the place is normally open: `open` of them a week.
  # Whole weeks are fitted and judged, so leaving out the closed weekdays keeps a
  # fixed number of days per week and `rem(day, open)` still names the weekday.
  defp place_errors(place, others, start, weeks) do
    from = start - @fit
    count = min(@fit + 7 * Enum.max(weeks), tuple_size(place) - from)
    own = slice(place, from, count)
    weekdays = open_weekdays(own)
    open = length(weekdays)
    fit = div(@fit, 7) * open
    own = keep(own, weekdays)

    with [_ | _] = rows <- comparison_rows(others, from, count, weekdays),
         {:ok, combined} <- combine(own, rows, open),
         gaps = Enum.zip_with(own, combined, &if(&1 && &2, do: &1 - &2)),
         {:ok, levels} <- weekday_levels(gaps, open) do
      after_start =
        gaps
        |> Enum.drop(fit)
        |> Enum.with_index(fit)
        |> Enum.map(fn {gap, day} ->
          level = levels[rem(day, open)]
          gap && level && gap - level
        end)

      Enum.map(weeks, &window_mean(after_start, open * &1))
    else
      _ -> Enum.map(weeks, fn _ -> nil end)
    end
  end

  # Weekdays, counted from the first fitting day, on which the place is normally
  # open. Only the fitting days are read, so nothing after the start matters.
  @doc false
  def open_weekdays(own) do
    seen =
      own
      |> Enum.take(@fit)
      |> Enum.with_index()
      |> Enum.reject(fn {value, _} -> is_nil(value) end)
      |> Enum.frequencies_by(fn {_, day} -> rem(day, 7) end)

    open = Enum.filter(0..6, &(Map.get(seen, &1, 0) > @closed_at_most))
    if length(open) >= @fewest_open, do: open, else: Enum.to_list(0..6)
  end

  defp keep(values, weekdays) when length(weekdays) == 7, do: values

  defp keep(values, weekdays) do
    for {value, day} <- Enum.with_index(values), rem(day, 7) in weekdays, do: value
  end

  defp window_mean(values, days) do
    seen = values |> Enum.take(days) |> Enum.reject(&is_nil/1)
    if 10 * length(seen) >= 9 * days, do: Enum.sum(seen) / length(seen)
  end

  # Comparison places with 90% of the fitting days, each relative to its own mean
  # over them.
  defp comparison_rows(others, from, count, weekdays) do
    fit = div(@fit, 7) * length(weekdays)

    for other <- others,
        row = other |> slice(from, count) |> keep(weekdays),
        seen = row |> Enum.take(fit) |> Enum.reject(&is_nil/1),
        10 * length(seen) >= 9 * fit do
      mean = Enum.sum(seen) / length(seen)
      Enum.map(row, &(&1 && &1 - mean))
    end
  end

  defp combine(own, rows, open) do
    fit = div(@fit, 7) * open

    average =
      Enum.zip_with(rows, fn day ->
        case Enum.reject(day, &is_nil/1) do
          [] -> nil
          seen -> Enum.sum(seen) / length(seen)
        end
      end)

    filled = Enum.map(rows, &fill(&1, rows, average, open))

    usable =
      own |> Enum.zip_with(average, &(not is_nil(&1) and not is_nil(&2))) |> Enum.take(fit)

    if 2 * Enum.count(usable, & &1) >= fit do
      weights =
        simplex_weights(Enum.map(filled, &centred(&1, usable)), centred(own, usable))

      {:ok,
       Enum.zip_with([average | filled], fn [mean | day] ->
         if mean, do: dot(weights, day)
       end)}
    else
      :error
    end
  end

  # A missing day is taken as the average of the other places plus how far this
  # place usually is from that average on the same weekday.
  defp fill(row, rows, average, open) do
    if Enum.any?(row, &is_nil/1) do
      offsets =
        [row | rows]
        |> Enum.zip_with(fn [value | day] ->
          # `day` includes this place; compare it with the rest.
          seen = Enum.reject(day, &is_nil/1)
          rest = length(seen) - 1
          if value && rest > 0, do: value - (Enum.sum(seen) - value) / rest
        end)
        |> Enum.take(div(@fit, 7) * open)
        |> weekday_means(open)

      [row, average]
      |> Enum.zip()
      |> Enum.with_index(fn {value, mean}, day ->
        value || (mean && mean + (offsets[rem(day, open)] || 0.0))
      end)
    else
      row
    end
  end

  defp weekday_means(values, open) do
    values
    |> Enum.with_index()
    |> Enum.reject(fn {value, _} -> is_nil(value) end)
    |> Enum.group_by(fn {_, day} -> rem(day, open) end, &elem(&1, 0))
    |> Map.new(fn {weekday, seen} -> {weekday, Enum.sum(seen) / length(seen)} end)
  end

  defp centred(row, usable) do
    values = for {value, true} <- Enum.zip(row, usable), do: value
    mean = Enum.sum(values) / length(values)
    Enum.map(values, &(&1 - mean))
  end

  # Mean gap on each weekday over the last days before the start. A weekday never
  # seen there has no level, so its later days count as missing.
  defp weekday_levels(gaps, open) do
    fit = div(@fit, 7) * open
    days = div(@base, 7) * open

    base =
      gaps
      |> Enum.take(fit)
      |> Enum.with_index(fn gap, day -> if day >= fit - days, do: gap end)

    # 60 of the 91 days for a place open all week.
    if @base * Enum.count(base, & &1) >= 60 * days,
      do: {:ok, weekday_means(base, open)},
      else: :error
  end

  # Least squares of `target` on `rows` with weights that are zero or more and sum
  # to one, by accelerated projected gradient.
  @doc false
  def simplex_weights([_], _target), do: [1.0]

  def simplex_weights(rows, target) do
    gram = Enum.map(rows, fn a -> Enum.map(rows, &dot(a, &1)) end)
    towards = Enum.map(rows, &dot(&1, target))
    # The largest row sum bounds the largest eigenvalue.
    bound = gram |> Enum.map(fn row -> Enum.sum_by(row, &abs/1) end) |> Enum.max()
    step = 1.0 / max(bound, 1.0e-12)
    start = List.duplicate(1.0 / length(rows), length(rows))

    {weights, _, _} =
      Enum.reduce(1..300, {start, start, 1.0}, fn _, {current, ahead, momentum} ->
        next =
          [ahead, gram, towards]
          |> Enum.zip_with(fn [a, row, b] -> a - step * (dot(row, ahead) - b) end)
          |> project()

        following = (1 + :math.sqrt(1 + 4 * momentum * momentum)) / 2
        push = (momentum - 1) / following
        {next, Enum.zip_with(next, current, &(&1 + push * (&1 - &2))), following}
      end)

    weights
  end

  # Nearest point with coordinates of zero or more that sum to one.
  defp project(values) do
    {_, _, shift} =
      values
      |> Enum.sort(:desc)
      |> Enum.reduce({0.0, 1, 0.0}, fn value, {sum, k, shift} ->
        sum = sum + value
        candidate = (sum - 1.0) / k
        {sum, k + 1, if(value > candidate, do: candidate, else: shift)}
      end)

    Enum.map(values, &max(&1 - shift, 0.0))
  end

  # ---------------------------------------------------------------------------
  # Input
  # ---------------------------------------------------------------------------

  defp study!(places, opts) do
    unless is_map(places) and map_size(places) > 0 do
      raise ArgumentError, "places must be a map from name to a map of dates to values"
    end

    changed = Keyword.get(opts, :changed)

    unless is_list(changed) and changed != [] and changed == Enum.uniq(changed) do
      raise ArgumentError, ":changed must be a non-empty list of different place names"
    end

    case changed -- Map.keys(places) do
      [] -> :ok
      unknown -> raise ArgumentError, "unknown places in :changed: #{inspect(unknown)}"
    end

    others = places |> Map.drop(changed) |> Map.keys() |> Enum.sort()
    needed = length(changed) + @min_comparisons

    if length(others) < needed do
      raise ArgumentError,
            "#{length(changed)} changed places need at least #{needed} comparison places, " <>
              "got #{length(others)}"
    end

    {first, last} = dates!(places)

    at = Keyword.get(opts, :change_date, Date.add(last, 1))

    unless match?(%Date{}, at) do
      raise ArgumentError, ":change_date must be a Date, got: #{inspect(at)}"
    end

    unless Enum.any?(places, fn {_, values} -> seen_before?(values, at) end) do
      raise ArgumentError, "no place has a value in the 14 days before #{at}"
    end

    # Days between the end of the data and the change are missing days.
    length = max(Date.diff(last, first) + 1, Date.diff(at, first))
    logs = Map.new(places, fn {name, values} -> {name, logs(values, first, length)} end)

    others
    |> build(changed, logs)
    |> Map.merge(%{first: first, at: Date.diff(at, first), length: length})
  end

  # The changed group, its comparisons, and the unchanged groups of the same size
  # with theirs. Changed places are never used by the unchanged groups.
  @doc false
  def build(others, changed, logs) do
    %{
      changed: Enum.map(changed, &logs[&1]),
      others: Enum.map(others, &logs[&1]),
      placebos:
        for group <- Enum.chunk_every(others, length(changed), length(changed), :discard) do
          {Enum.map(group, &logs[&1]), Enum.map(others -- group, &logs[&1])}
        end
    }
  end

  # From the first usable value to the last date given, even if its value is missing.
  defp dates!(places) do
    entries = for {name, values} <- places, entry <- entries!(name, values), do: entry
    usable = for {day, value} <- entries, value && value > 0, do: day
    if usable == [], do: raise(ArgumentError, "places have no values above zero")
    {Enum.min(usable, Date), entries |> Enum.map(&elem(&1, 0)) |> Enum.max(Date)}
  end

  defp seen_before?(values, at) do
    Enum.any?(1..14, fn days ->
      value = values[Date.add(at, -days)]
      value && value > 0
    end)
  end

  defp entries!(name, values) when is_map(values) and not is_struct(values) do
    Enum.each(values, fn
      {%Date{}, value} when is_number(value) or is_nil(value) ->
        :ok

      other ->
        raise ArgumentError,
              "#{inspect(name)}: entries must be a Date and a number or nil, got: #{inspect(other)}"
    end)

    values
  end

  defp entries!(name, _values) do
    raise ArgumentError, "#{inspect(name)}: values must be a map from date to number"
  end

  @doc false
  def logs(values, first, length) do
    0..(length - 1)
    |> Enum.map(fn i ->
      value = values[Date.add(first, i)]
      if value && value > 0, do: :math.log(value)
    end)
    |> List.to_tuple()
  end

  defp validate_keys!(opts, known) do
    case Keyword.keys(opts) -- known do
      [] -> :ok
      unknown -> raise ArgumentError, "unknown options: #{inspect(unknown)}"
    end
  end

  defp week!(week) when is_integer(week) and week in 1..12, do: :ok

  defp week!(week) do
    raise ArgumentError, "weeks must be whole numbers from 1 to 12, got: #{inspect(week)}"
  end

  # ---------------------------------------------------------------------------
  # Helpers
  # ---------------------------------------------------------------------------

  defp detectable(sd, periods) do
    size = (t(periods) + @z_power) * sd
    %{detectable_rise: ratio(size), detectable_fall: -ratio(-size)}
  end

  @doc false
  def t(periods), do: elem(@t, min(periods, 30) - @min_periods)

  defp slice(values, from, count), do: Enum.map(from..(from + count - 1)//1, &elem(values, &1))
  defp dot(a, b), do: dot(a, b, 0.0)
  defp dot([x | a], [y | b], sum), do: dot(a, b, sum + x * y)
  defp dot([], [], sum), do: sum
  defp ratio(log), do: :math.exp(min(log, 50.0)) - 1.0

  defp median(values) do
    sorted = Enum.sort(values)
    middle = div(length(sorted), 2)

    if rem(length(sorted), 2) == 1,
      do: Enum.at(sorted, middle),
      else: (Enum.at(sorted, middle - 1) + Enum.at(sorted, middle)) / 2
  end
end
