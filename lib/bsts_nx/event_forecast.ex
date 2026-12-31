defmodule BstsNx.EventForecast do
  @moduledoc """
  Forecast one upcoming event from similar past events.

  For things that happen as separate events rather than on every day: matches,
  concerts, product launches, special broadcasts.

    * `forecast/3` — per request: past events and the details of the next one in,
      an estimate and a range out. One filter pass, no sampling.
    * `learn_label_effects/2` — now and then: how much each name (a performer, a
      visiting side, a title) usually adds or takes away.

  ## Use

  Both functions add effects together. For quantities where effects are
  percentages, such as attendance or sales, pass logarithms and convert back:

      history = [
        %{value: :math.log(1200), features: %{evening: true}, labels: ["harbour"]},
        %{value: :math.log(900), features: %{evening: false}, labels: ["summit"]}
      ]

      result =
        BstsNx.EventForecast.forecast(
          history,
          %{features: %{evening: true}, labels: ["summit"]},
          obs_var: 0.05,
          process_var: 0.001,
          label_effects: %{"harbour" => 0.2, "summit" => -0.1}
        )

      :math.exp(result.mean)
      {:math.exp(result.lower), :math.exp(result.upper)}

  `exp(mean)` is the middle of the forecast, not its average. To forecast a rate,
  subtract the log of the size (seats, population) from each value and add it back
  at the end.

  ## Method

  The value of an event is a level that drifts from one event to the next, plus an
  effect for each feature, plus the known effects of its labels, plus noise. The
  level and the feature effects start from the values you give and are updated by
  each past event. The drift counts events, not days.

  ## What to know before relying on it

    * The variances are yours to set. Choose them on older events and check them on
      later ones; this module does not learn them.
    * The range treats the variances and the label effects as exactly known, so it
      can be too narrow. `BstsNx.EventBacktest` counts how often it holds on your own
      past events and finds the correction for `:range_scale`.
    * An event unlike anything in the history gets an estimate anyway. Look at
      `:history_count` and `:unknown_labels`.
    * Pass only what was known when the forecast would have been made. Label effects
      learned from later events make a test look better than it is.
    * No held-out test on public data has been published for this module.
  """

  alias BstsNx.KalmanFilter
  alias BstsNx.Utils
  alias BstsNx.Validation

  @forecast_options [
    :obs_var,
    :process_var,
    :level,
    :level_var,
    :feature_effects,
    :feature_var,
    :label_effects,
    :alpha,
    :range_scale
  ]
  @learn_options [:shrinkage, :max_iterations, :tolerance]

  @type features :: %{optional(term()) => number() | boolean()}

  @type past_event :: %{
          required(:value) => number() | nil,
          optional(:features) => features(),
          optional(:labels) => [term()],
          optional(term()) => term()
        }

  @type event :: %{
          optional(:features) => features(),
          optional(:labels) => [term()],
          optional(term()) => term()
        }

  @type forecast :: %{
          mean: float(),
          variance: float(),
          lower: float(),
          upper: float(),
          label_effect: float(),
          unknown_labels: [term()],
          history_count: non_neg_integer()
        }

  @type learned :: %{
          effects: %{optional(term()) => float()},
          counts: %{optional(term()) => pos_integer()},
          iterations: non_neg_integer(),
          converged: boolean()
        }

  @doc """
  Forecasts one event from past events, oldest first.

  Every past event needs the same feature names as the event being forecast. A
  `nil` value means the event happened but was not measured. `true` and `false`
  count as 1 and 0.

  ## Options

    * `:obs_var` - variance of one event around its expected value (required)
    * `:process_var` - how much the level's variance grows per event (required;
      `0.0` for a level that never drifts)
    * `:level` - starting level. Defaults to the median past value after removing
      the known label and starting feature effects. Required when nothing in the
      history was measured.
    * `:level_var` - uncertainty of the starting level (default `1.0`)
    * `:feature_effects` - map of starting feature effects (default `0.0` each)
    * `:feature_var` - uncertainty of the starting feature effects, as one number or
      a map (default `0.1`)
    * `:label_effects` - map of known label effects, such as the `:effects` from
      `learn_label_effects/2`. Labels not in the map count as zero.
    * `:alpha` - the range covers `1 - alpha` (default `0.05`)
    * `:range_scale` - multiplies the width of the range (default `1.0`). Learn it with
      `BstsNx.EventBacktest.range_scale/2`. It does not change `:variance`.

  The default `:level_var` and `:feature_var` suit values in logs.

  ## Result

    * `:mean`, `:variance`, `:lower`, `:upper` - the forecast for a new event,
      including its noise, on the scale of the values
    * `:label_effect` - the part of `:mean` that comes from labels
    * `:unknown_labels` - the event's labels with no known effect
    * `:history_count` - past events with a value

  ## Examples

      iex> history = for v <- [10.0, 12.0, 11.0], do: %{value: v}
      iex> r = BstsNx.EventForecast.forecast(history, %{}, obs_var: 1.0, process_var: 0.0, level_var: 1.0e6)
      iex> {Float.round(r.mean, 3), r.history_count}
      {11.0, 3}
  """
  @spec forecast([past_event()], event(), keyword()) :: forecast()
  def forecast(history, event, opts) when is_list(history) and is_map(event) and is_list(opts) do
    validate_options!(opts, @forecast_options)
    obs_var = variance!(Keyword.get(opts, :obs_var), ":obs_var")
    if obs_var == 0.0, do: raise(ArgumentError, ":obs_var must be greater than zero")
    process_var = variance!(Keyword.get(opts, :process_var), ":process_var")
    level_var = variance!(Keyword.get(opts, :level_var, 1.0), ":level_var")
    alpha = Keyword.get(opts, :alpha, 0.05)
    Validation.validate_alpha!(alpha)
    range_scale = variance!(Keyword.get(opts, :range_scale, 1.0), ":range_scale")
    known = label_effects!(Keyword.get(opts, :label_effects, %{}))

    event_features = features!(event, "the event")
    names = event_features |> Map.keys() |> Enum.sort()
    start = per_feature!(Keyword.get(opts, :feature_effects, %{}), names, ":feature_effects", 0.0)
    vars = feature_vars!(Keyword.get(opts, :feature_var, 0.1), names)

    past =
      history
      |> Enum.with_index(1)
      |> Enum.map(fn {e, i} -> past_row!(e, i, names, known) end)

    measured = for {y, row} <- past, y != nil, do: y - dot(row, start)

    level =
      case Keyword.get(opts, :level) do
        nil when measured == [] ->
          raise ArgumentError, ":level is required when no past event has a value"

        nil ->
          median(measured)

        level ->
          number!(level, ":level")
      end

    x0 = [level | start]
    p0 = [level_var | vars]
    row = [1.0 | Enum.map(names, &Map.fetch!(event_features, &1))]
    labels = labels!(event, "the event")
    label_effect = label_sum(labels, known)

    {state_mean, state_var} = filtered_moments(past, x0, p0, row, process_var, obs_var)
    mean = state_mean + label_effect
    # The level drifts once more between the last past event and this one.
    variance = max(state_var, 0.0) + process_var + obs_var
    half = range_scale * Utils.z_score(alpha) * :math.sqrt(variance)

    %{
      mean: mean,
      variance: variance,
      lower: mean - half,
      upper: mean + half,
      label_effect: label_effect,
      unknown_labels: Enum.reject(labels, &is_map_key(known, &1)),
      history_count: length(measured)
    }
  end

  @doc """
  Learns how much each label adds to, or takes from, the value of an event.

  Events may come from many series (venues, stores, regions). Give each a `:series`
  so its usual level is removed first: a busy venue then does not make every name
  that appears there look strong. `:features` are not used. If features matter,
  subtract their effects from `:value` first, or a label that always comes with a
  feature takes the credit for it.

  An event's labels share its value, and labels with few events are pulled towards
  zero, so a label seen once gets only a small effect. To keep the effects of one
  kind of event apart from another's, use labels such as `{:concert, "harbour"}`.

  Events without a value or without labels are allowed. Those without labels still
  count towards their series' usual level.

  ## Options

    * `:shrinkage` - how strongly effects are pulled towards zero, in events. An
      effect seen in this many events, alone on each, is halved. Default `15`.
    * `:tolerance` - stop when no effect moves more than this in a step (default
      `1.0e-6`)
    * `:max_iterations` - stop after this many steps regardless (default `2000`)

  Returns `:effects` for the `:label_effects` option of `forecast/3`, `:counts` with
  the number of events behind each, `:iterations`, and `:converged`.

  ## Examples

      iex> events = for {l, v} <- [{"a", 12.0}, {"b", 8.0}], _ <- 1..15, do: %{value: v, labels: [l]}
      iex> %{effects: effects} = BstsNx.EventForecast.learn_label_effects(events)
      iex> {Float.round(effects["a"], 3), Float.round(effects["b"], 3)}
      {1.0, -1.0}
  """
  @spec learn_label_effects([map()], keyword()) :: learned()
  def learn_label_effects(events, opts \\ []) when is_list(events) and is_list(opts) do
    validate_options!(opts, @learn_options)
    shrinkage = variance!(Keyword.get(opts, :shrinkage, 15), ":shrinkage")
    if shrinkage == 0.0, do: raise(ArgumentError, ":shrinkage must be greater than zero")
    tolerance = variance!(Keyword.get(opts, :tolerance, 1.0e-6), ":tolerance")
    max_iterations = Keyword.get(opts, :max_iterations, 2000)

    if not (is_integer(max_iterations) and max_iterations > 0) do
      raise ArgumentError,
            ":max_iterations must be a positive integer, got: #{inspect(max_iterations)}"
    end

    rows =
      for {e, i} <- Enum.with_index(events, 1),
          name = "event #{i}",
          y = value!(e, name),
          labels = labels!(e, name),
          y != nil,
          do: {Map.get(e, :series), labels, y}

    usual =
      rows
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 2))
      |> Map.new(fn {series, ys} -> {series, Enum.sum(ys) / length(ys)} end)

    rows =
      for {series, [_ | _] = labels, y} <- rows, do: {labels, length(labels), y - usual[series]}

    counts = rows |> Enum.flat_map(&elem(&1, 0)) |> Enum.frequencies()

    # Counting each event once per label it has bounds the step for every label, so
    # moving them all at once never overshoots.
    weights =
      Enum.reduce(rows, %{}, fn {labels, size, _}, acc ->
        Enum.reduce(labels, acc, fn l, acc -> Map.update(acc, l, size, &(&1 + size)) end)
      end)

    effects = Map.new(counts, fn {label, _} -> {label, 0.0} end)

    {effects, iterations, converged} =
      descend(rows, weights, effects, shrinkage, tolerance, max_iterations, 1)

    %{effects: effects, counts: counts, iterations: iterations, converged: converged}
  end

  defp descend([], _weights, effects, _shrinkage, _tolerance, _max, _step), do: {effects, 0, true}

  defp descend(rows, weights, effects, shrinkage, tolerance, max, step) do
    pull =
      Enum.reduce(rows, %{}, fn {labels, _, y}, acc ->
        left = y - label_sum(labels, effects)
        Enum.reduce(labels, acc, fn l, acc -> Map.update(acc, l, left, &(&1 + left)) end)
      end)

    {next, moved} =
      Enum.reduce(effects, {%{}, 0.0}, fn {label, effect}, {next, moved} ->
        change = (pull[label] - shrinkage * effect) / (weights[label] + shrinkage)
        {Map.put(next, label, effect + change), max(moved, abs(change))}
      end)

    cond do
      moved <= tolerance -> {next, step, true}
      step == max -> {next, step, false}
      true -> descend(rows, weights, next, shrinkage, tolerance, max, step + 1)
    end
  end

  defp filtered_moments([], x0, p0, row, _process_var, _obs_var) do
    {dot(row, x0), Enum.zip_reduce(row, p0, 0.0, fn h, p, acc -> acc + h * h * p end)}
  end

  defp filtered_moments(past, x0, p0, row, process_var, obs_var) do
    n = length(x0)
    ys = Enum.map(past, fn {y, _} -> y || :nan end)
    rows = Enum.map(past, fn {_, features} -> [1.0 | features] end)

    {xs, ps} =
      KalmanFilter.filter_defn_multi(
        f64(ys),
        Nx.eye(n, type: :f64),
        f64(rows),
        Nx.make_diagonal(f64([process_var | List.duplicate(0.0, n - 1)])),
        # As a tensor: a plain float would be rounded to f32 on the way in.
        f64(obs_var),
        f64(x0),
        Nx.make_diagonal(f64(p0))
      )

    last = length(past) - 1
    h = f64(row)
    {Nx.to_number(Nx.dot(h, xs[last])), Nx.to_number(Nx.dot(h, Nx.dot(ps[last], h)))}
  end

  defp f64(value), do: Nx.tensor(value, type: :f64)

  defp past_row!(event, index, names, known) do
    name = "past event #{index}"
    value = value!(event, name)
    features = features!(event, name)

    if Enum.sort(Map.keys(features)) != names do
      raise ArgumentError,
            "#{name} has features #{inspect(Enum.sort(Map.keys(features)))}, " <>
              "but the event being forecast has #{inspect(names)}"
    end

    offset = event |> labels!(name) |> label_sum(known)
    {value && value - offset, Enum.map(names, &Map.fetch!(features, &1))}
  end

  defp value!(event, name) do
    case event do
      %{value: nil} -> nil
      %{value: value} -> number!(value, "the value of #{name}")
      _ -> raise ArgumentError, "#{name} must be a map with a :value, got: #{inspect(event)}"
    end
  end

  defp features!(event, name) do
    case Map.get(event, :features, %{}) do
      features when is_map(features) and not is_struct(features) ->
        Map.new(features, fn
          {key, true} -> {key, 1.0}
          {key, false} -> {key, 0.0}
          {key, value} -> {key, number!(value, "feature #{inspect(key)} of #{name}")}
        end)

      other ->
        raise ArgumentError, "the :features of #{name} must be a map, got: #{inspect(other)}"
    end
  end

  defp labels!(event, name) do
    case Map.get(event, :labels, []) do
      labels when is_list(labels) ->
        Enum.uniq(labels)

      other ->
        raise ArgumentError, "the :labels of #{name} must be a list, got: #{inspect(other)}"
    end
  end

  defp label_effects!(effects) when is_map(effects) and not is_struct(effects), do: effects

  defp label_effects!(other) do
    raise ArgumentError, ":label_effects must be a map, got: #{inspect(other)}"
  end

  # Checks only the labels in use: the map may hold thousands.
  defp label_sum(labels, effects) do
    Enum.reduce(labels, 0.0, fn label, sum ->
      case effects do
        %{^label => effect} when is_number(effect) -> sum + effect
        %{^label => other} -> number!(other, "the effect of label #{inspect(label)}")
        _ -> sum
      end
    end)
  end

  defp feature_vars!(var, names) when is_number(var) do
    List.duplicate(variance!(var, ":feature_var"), length(names))
  end

  defp feature_vars!(vars, names) do
    vars |> per_feature!(names, ":feature_var", 0.1) |> Enum.map(&variance!(&1, ":feature_var"))
  end

  defp per_feature!(map, names, option, default) when is_map(map) do
    case Map.keys(map) -- names do
      [] -> Enum.map(names, &number!(Map.get(map, &1, default), option))
      extra -> raise ArgumentError, "#{option} names unknown features: #{inspect(extra)}"
    end
  end

  defp per_feature!(other, _names, option, _default) do
    raise ArgumentError, "#{option} must be a map of features, got: #{inspect(other)}"
  end

  defp variance!(value, name) do
    value = number!(value, name)
    if value < 0, do: raise(ArgumentError, "#{name} must not be negative, got: #{value}")
    value
  end

  defp number!(value, name) do
    if not is_number(value),
      do: raise(ArgumentError, "#{name} must be a number, got: #{inspect(value)}")

    value * 1.0
  end

  defp validate_options!(opts, allowed) do
    case Keyword.keys(opts) -- allowed do
      [] -> :ok
      unknown -> raise ArgumentError, "unknown options: #{inspect(unknown)}"
    end
  end

  defp dot(a, b), do: Enum.zip_reduce(a, b, 0.0, fn x, y, acc -> acc + x * y end)

  defp median(values) do
    sorted = Enum.sort(values)
    n = length(sorted)
    mid = div(n, 2)

    if rem(n, 2) == 1,
      do: Enum.at(sorted, mid),
      else: (Enum.at(sorted, mid - 1) + Enum.at(sorted, mid)) / 2
  end
end
