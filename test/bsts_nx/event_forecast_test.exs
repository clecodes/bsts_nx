defmodule BstsNx.EventForecastTest do
  use ExUnit.Case, async: true

  alias BstsNx.EventForecast

  doctest BstsNx.EventForecast

  @settings [obs_var: 0.4, process_var: 0.03, level_var: 2.0, level: 5.0]

  # The same model written as one joint normal distribution over all events, with no
  # filter involved: the level shares its variance between events, growing by
  # `process_var` per event, and each feature effect is shared through its product.
  defp exact(history, event, names, opts) do
    start = opts[:feature_effects] || %{}
    effect_var = opts[:feature_var]
    row = fn e -> for n <- names, do: e.features[n] * 1.0 end
    prior = fn x -> opts[:level] + dot(x, for(n <- names, do: start[n] || 0.0)) end

    cov = fn {i, x}, {j, y} ->
      shared = Enum.zip_with(x, y, &(&1 * &2)) |> dot(for n <- names, do: effect_var[n])
      opts[:level_var] + opts[:process_var] * min(i, j) + shared
    end

    seen = for {e, i} <- Enum.with_index(history, 1), e.value != nil, do: {{i, row.(e)}, e.value}
    new = {length(history) + 1, row.(event)}
    r = opts[:obs_var]

    k =
      for {{a, _}, i} <- Enum.with_index(seen) do
        for {{b, _}, j} <- Enum.with_index(seen), do: cov.(a, b) + if(i == j, do: r, else: 0.0)
      end

    c = for {a, _} <- seen, do: cov.(a, new)
    w = Nx.LinAlg.solve(Nx.tensor(k, type: :f64), Nx.tensor(c, type: :f64)) |> Nx.to_flat_list()
    left = for {{_, x}, y} <- seen, do: y - prior.(x)
    {prior.(elem(new, 1)) + dot(w, left), cov.(new, new) + r - dot(w, c)}
  end

  defp dot(a, b), do: Enum.zip_reduce(a, b, 0.0, fn x, y, acc -> acc + x * y end)

  defp events(values) do
    for {v, i} <- Enum.with_index(values) do
      %{value: v, features: %{late: rem(i, 2), size: i / 4}}
    end
  end

  describe "forecast/3" do
    test "matches the joint normal distribution of the same model" do
      history = events([4.8, 5.9, 5.1, 6.4, 5.0, 7.1, 5.6])
      event = %{features: %{late: 1, size: 1.3}}

      opts =
        @settings ++ [feature_effects: %{late: 0.5}, feature_var: %{late: 0.2, size: 0.6}]

      {mean, variance} = exact(history, event, [:late, :size], opts)
      result = EventForecast.forecast(history, event, opts)

      assert_in_delta result.mean, mean, 1.0e-9
      assert_in_delta result.variance, variance, 1.0e-9
      assert result.history_count == 7
    end

    test "an unmeasured event still lets the level drift" do
      history = events([4.8, nil, 5.1, nil, nil])
      event = %{features: %{late: 0, size: 1.0}}
      opts = @settings ++ [feature_var: %{late: 0.2, size: 0.6}]

      {mean, variance} = exact(history, event, [:late, :size], opts)
      result = EventForecast.forecast(history, event, opts)

      assert_in_delta result.mean, mean, 1.0e-9
      assert_in_delta result.variance, variance, 1.0e-9
      assert result.history_count == 2
    end

    test "with no history it returns the starting beliefs" do
      result =
        EventForecast.forecast(
          [],
          %{features: %{late: true}},
          @settings ++ [feature_effects: %{late: 0.5}, feature_var: 0.2]
        )

      assert_in_delta result.mean, 5.5, 1.0e-12
      assert_in_delta result.variance, 2.0 + 0.2 + 0.03 + 0.4, 1.0e-12
      assert result.history_count == 0
    end

    test "history that was never measured gives the same estimate and a wider range" do
      event = %{}
      none = EventForecast.forecast([], event, @settings)
      unmeasured = EventForecast.forecast([%{value: nil}, %{value: nil}], event, @settings)

      assert_in_delta unmeasured.mean, none.mean, 1.0e-12
      assert_in_delta unmeasured.variance, none.variance + 2 * 0.03, 1.0e-12
    end

    test "label effects are taken out of the past and added to the event" do
      plain = for v <- [5.0, 5.4, 4.9], do: %{value: v}

      labelled =
        for {e, l} <- Enum.zip(plain, ["a", "b", "a"]),
            do: %{value: e.value + %{"a" => 1.0, "b" => -2.0}[l], labels: [l]}

      effects = %{"a" => 1.0, "b" => -2.0}
      base = EventForecast.forecast(plain, %{}, @settings)

      result =
        EventForecast.forecast(
          labelled,
          %{labels: ["b", "new", "b"]},
          [label_effects: effects] ++ @settings
        )

      assert_in_delta result.mean, base.mean - 2.0, 1.0e-12
      assert_in_delta result.variance, base.variance, 1.0e-12
      assert result.label_effect == -2.0
      assert result.unknown_labels == ["new"]
    end

    test "the starting level defaults to the median of what is left" do
      history = [
        %{value: 3.0, labels: ["a"], features: %{late: true}},
        %{value: 1.0, labels: [], features: %{late: false}},
        %{value: 9.0, labels: [], features: %{late: false}}
      ]

      opts = [
        obs_var: 0.4,
        process_var: 0.03,
        label_effects: %{"a" => 0.5},
        feature_effects: %{late: 0.25}
      ]

      event = %{features: %{late: false}}

      assert EventForecast.forecast(history, event, opts) ==
               EventForecast.forecast(history, event, [level: 2.25] ++ opts)
    end

    test "alpha sets the width of the range and nothing else" do
      history = events([4.8, 5.9, 5.1])
      event = %{features: %{late: 1, size: 1}}
      wide = EventForecast.forecast(history, event, @settings)
      narrow = EventForecast.forecast(history, event, [alpha: 0.2] ++ @settings)

      assert narrow.mean == wide.mean
      assert_in_delta wide.upper - wide.mean, 1.959964 * :math.sqrt(wide.variance), 1.0e-5
      assert_in_delta narrow.upper - narrow.mean, 1.281552 * :math.sqrt(wide.variance), 1.0e-5
      assert_in_delta wide.mean - wide.lower, wide.upper - wide.mean, 1.0e-12
    end

    test "true and false count as one and zero" do
      as = fn on, off ->
        EventForecast.forecast(
          [%{value: 5.0, features: %{late: on}}, %{value: 4.0, features: %{late: off}}],
          %{features: %{late: on}},
          @settings
        )
      end

      assert as.(true, false) == as.(1, 0)
    end

    test "about 80% of simulated events fall in the 80% range" do
      {inside, _} =
        Enum.map_reduce(1..600, :rand.seed_s(:exsss, 11), fn _, rand ->
          {level, rand} = :rand.normal_s(5.0, 2.0, rand)
          {effect, rand} = :rand.normal_s(0.0, 0.3, rand)

          {events, {_, rand}} =
            Enum.map_reduce(1..12, {level, rand}, fn i, {level, rand} ->
              {step, rand} = :rand.normal_s(0.0, 0.03, rand)
              {noise, rand} = :rand.normal_s(0.0, 0.4, rand)
              level = level + step
              late = rem(i, 2)
              {%{value: level + late * effect + noise, features: %{late: late}}, {level, rand}}
            end)

          {history, [event]} = Enum.split(events, 11)
          opts = [feature_var: 0.3, alpha: 0.2] ++ @settings
          r = EventForecast.forecast(history, Map.delete(event, :value), opts)
          {r.lower <= event.value and event.value <= r.upper, rand}
        end)

      # Four standard errors either side.
      assert_in_delta Enum.count(inside, & &1) / 600, 0.8, 0.066
    end

    test "says what is wrong with the input" do
      ok = [%{value: 5.0, features: %{late: true}}]
      event = %{features: %{late: true}}
      run = fn history, event, opts -> EventForecast.forecast(history, event, opts) end

      assert_raise ArgumentError, ~r/:obs_var must be a number/, fn ->
        run.(ok, event, process_var: 0.1)
      end

      assert_raise ArgumentError, ~r/:process_var must be a number/, fn ->
        run.(ok, event, obs_var: 0.1)
      end

      assert_raise ArgumentError, ~r/greater than zero/, fn ->
        run.(ok, event, obs_var: 0, process_var: 0)
      end

      assert_raise ArgumentError, ~r/must not be negative/, fn ->
        run.(ok, event, obs_var: 1, process_var: -1)
      end

      assert_raise ArgumentError, ~r/unknown options: \[:oops\]/, fn ->
        run.(ok, event, [oops: 1] ++ @settings)
      end

      assert_raise ArgumentError, ~r/past event 1 has features \[:late\]/, fn ->
        run.(ok, %{}, @settings)
      end

      assert_raise ArgumentError, ~r/unknown features: \[:early\]/, fn ->
        run.(ok, event, [feature_effects: %{early: 1.0}] ++ @settings)
      end

      assert_raise ArgumentError, ~r/:level is required/, fn ->
        run.([%{value: nil}], %{}, obs_var: 1, process_var: 0)
      end

      assert_raise ArgumentError, ~r/value of past event 1 must be a number/, fn ->
        run.([%{value: "5"}], %{}, @settings)
      end

      assert_raise ArgumentError, ~r/effect of label "a" must be a number/, fn ->
        run.([], %{labels: ["a"]}, [label_effects: %{"a" => "big"}] ++ @settings)
      end

      assert_raise ArgumentError, ~r/must be a map with a :value/, fn ->
        run.([%{}], %{}, @settings)
      end
    end
  end

  describe "learn_label_effects/2" do
    test "solves the shrunken least squares problem" do
      rows = [
        {["a", "b"], 6.0},
        {["a", "c"], 4.0},
        {["b", "c"], 9.0},
        {["a"], 5.5},
        {["c"], 7.0},
        {["b", "c", "d"], 8.0}
      ]

      labels = ["a", "b", "c", "d"]
      average = Enum.sum(Enum.map(rows, &elem(&1, 1))) / length(rows)
      x = for {ls, _} <- rows, do: for(l <- labels, do: if(l in ls, do: 1.0, else: 0.0))
      x = Nx.tensor(x, type: :f64)
      y = Nx.tensor(for({_, v} <- rows, do: v - average), type: :f64)
      penalised = Nx.add(Nx.dot(Nx.transpose(x), x), Nx.multiply(3.0, Nx.eye(4, type: :f64)))
      expected = Nx.LinAlg.solve(penalised, Nx.dot(Nx.transpose(x), y)) |> Nx.to_flat_list()

      learned =
        for({ls, v} <- rows, do: %{value: v, labels: ls})
        |> EventForecast.learn_label_effects(shrinkage: 3, tolerance: 1.0e-12)

      assert learned.converged
      assert learned.counts == %{"a" => 3, "b" => 3, "c" => 4, "d" => 1}
      for {l, e} <- Enum.zip(labels, expected), do: assert_in_delta(learned.effects[l], e, 1.0e-9)
    end

    test "recovers planted effects from series of different sizes" do
      truth = %{"harbour" => 0.8, "summit" => -0.5, "valley" => 0.1, "coast" => -0.4}
      names = Map.keys(truth)

      {events, _} =
        Enum.map_reduce(1..1200, :rand.seed_s(:exsss, 5), fn i, rand ->
          {a, rand} = :rand.uniform_s(4, rand)
          {gap, rand} = :rand.uniform_s(3, rand)
          labels = [Enum.at(names, a - 1), Enum.at(names, rem(a - 1 + gap, 4))]
          {noise, rand} = :rand.normal_s(0.0, 0.04, rand)
          series = rem(i, 3)
          value = 10.0 * series + Enum.sum(Enum.map(labels, &truth[&1])) + noise
          {%{series: series, labels: labels, value: value}, rand}
        end)

      learned = EventForecast.learn_label_effects(events)
      assert learned.converged
      for {l, e} <- truth, do: assert_in_delta(learned.effects[l], e, 0.06)
    end

    test "a label seen once is pulled much closer to zero than a common one" do
      events =
        for(_ <- 1..60, do: %{value: 6.0, labels: ["common"]}) ++
          for(_ <- 1..60, do: %{value: 4.0}) ++ [%{value: 6.0, labels: ["once"]}]

      %{effects: effects} = EventForecast.learn_label_effects(events)
      assert effects["common"] > 0.7
      assert effects["once"] > 0 and effects["once"] < 0.1
    end

    test "converges when every event has the same many labels" do
      events =
        for i <- 1..40,
            do: %{
              value: rem(i, 2) * 4.0,
              labels: if(rem(i, 2) == 1, do: Enum.to_list(1..9), else: [])
            }

      learned = EventForecast.learn_label_effects(events)
      assert learned.converged
      assert Enum.all?(Map.values(learned.effects), &(&1 > 0 and &1 < 1))
    end

    test "says when it stopped early" do
      events = [%{value: 1.0, labels: ["a"]}, %{value: 3.0, labels: ["a", "b"]}]
      learned = EventForecast.learn_label_effects(events, max_iterations: 2, tolerance: 0)
      refute learned.converged
      assert learned.iterations == 2
    end

    test "events without values or labels, and no events at all" do
      assert %{effects: e, converged: true} = EventForecast.learn_label_effects([])
      assert e == %{}

      learned =
        EventForecast.learn_label_effects([%{value: nil, labels: ["a"]}, %{value: 2.0}])

      assert learned.effects == %{}
    end

    test "says what is wrong with the input" do
      assert_raise ArgumentError, ~r/unknown options/, fn ->
        EventForecast.learn_label_effects([], ridge: 1)
      end

      assert_raise ArgumentError, ~r/greater than zero/, fn ->
        EventForecast.learn_label_effects([], shrinkage: 0)
      end

      assert_raise ArgumentError, ~r/:labels of event 1 must be a list/, fn ->
        EventForecast.learn_label_effects([%{value: 1.0, labels: "a"}])
      end
    end
  end
end
