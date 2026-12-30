defmodule BstsNx.EventBacktestTest do
  use ExUnit.Case, async: true

  alias BstsNx.EventBacktest
  alias BstsNx.EventForecast

  doctest BstsNx.EventBacktest

  @settings [obs_var: 0.5, process_var: 0.02, level_var: 2.0]

  # Forecasts whose stated spread is 1 but whose real spread is `spread`.
  defp results(n, spread, opts \\ []) do
    start = opts[:start] || 0
    rand = :rand.seed_s(:exsss, opts[:seed] || 3)

    {rows, _} =
      Enum.map_reduce(1..n, rand, fn i, rand ->
        {noise, rand} = :rand.normal_s(rand)
        time = start + i
        {%{value: spread * noise, mean: 0.0, variance: 1.0, time: time, cutoff: time - 5}, rand}
      end)

    rows
  end

  describe "run/3" do
    test "each forecast equals one made by hand from the events known by then" do
      events =
        for t <- 1..12, s <- [:a, :b] do
          %{time: t, series: s, value: t / 3 + if(s == :a, do: 0, else: 5), labels: [rem(t, 2)]}
        end

      settings = [label_effects: %{0 => 0.2, 1 => -0.1}] ++ @settings
      results = EventBacktest.run(Enum.reverse(events), settings, lead: 3, from: 6)

      assert length(results) == 14
      assert Enum.map(results, & &1.time) == Enum.sort(Enum.map(results, & &1.time))

      for r <- results do
        history = Enum.filter(events, &(&1.series == r.series and &1.time <= r.time - 3))
        by_hand = EventForecast.forecast(history, %{labels: [rem(r.time, 2)]}, settings)
        assert Map.take(r, Map.keys(by_hand)) == by_hand
        assert r.cutoff == r.time - 3
      end
    end

    test "nothing after the cutoff changes a forecast, including the event itself" do
      events = for t <- 1..10, do: %{time: t, value: t * 1.0}
      changed = Enum.map(events, &if(&1.time > 6, do: %{&1 | value: 1.0e6}, else: &1))
      at_8 = fn events -> EventBacktest.run(events, @settings, lead: 2) |> Enum.at(5) end

      assert at_8.(events).time == 8
      assert at_8.(events).mean == at_8.(changed).mean
    end

    test "settings can depend on the cutoff, and never see the value" do
      parent = self()
      events = for t <- 1..5, do: %{time: t, value: 1.0 * t, name: "n#{t}"}

      settings = fn event, cutoff ->
        send(parent, {event, cutoff})
        [level: cutoff * 1.0] ++ @settings
      end

      [first | _] = EventBacktest.run(events, settings, lead: 1)
      assert_received {%{time: 2, name: "n2"} = seen, 1}
      refute Map.has_key?(seen, :value)

      assert first.mean ==
               EventForecast.forecast([%{value: 1.0}], %{}, [level: 1.0] ++ @settings).mean
    end

    test "works with dates" do
      events = for d <- 1..9, do: %{time: Date.new!(2026, 1, d), value: d * 1.0}

      results = EventBacktest.run(events, @settings, lead: 7)
      assert [%{cutoff: ~D[2026-01-01], history_count: 1}, %{history_count: 2}] = results

      assert [%{time: ~D[2026-01-09]}] =
               EventBacktest.run(events, @settings, lead: 7, from: ~D[2026-01-09])
    end

    test "limits history, and skips events with too little of it or no value" do
      events = for t <- 1..8, do: %{time: t, value: if(t in [1, 8], do: nil, else: 1.0 * t)}

      results = EventBacktest.run(events, @settings, lead: 1, min_history: 2, max_history: 3)
      assert Enum.map(results, & &1.time) == [4, 5, 6, 7]
      assert Enum.map(results, & &1.history_count) == [2, 3, 3, 3]

      level = [level: 0.0] ++ @settings
      no_history = EventBacktest.run(events, level, lead: 1, min_history: 0)
      assert hd(no_history).time == 2
      assert hd(no_history).history_count == 0
    end
  end

  describe "range_scale/2" do
    test "ranges stretched by it hold as often as promised on new forecasts" do
      past = results(4000, 1.7)
      new = results(4000, 1.7, seed: 99)

      for alpha <- [0.2, 0.05] do
        scale = EventBacktest.range_scale(past, alpha: alpha)
        assert_in_delta scale, 1.7, 0.12
        half = scale * BstsNx.Utils.z_score(alpha)
        held = Enum.count(new, &(abs(&1.value) <= half)) / 4000
        assert_in_delta held, 1 - alpha, 0.035
      end
    end

    test "narrows ranges that were too wide" do
      assert_in_delta EventBacktest.range_scale(results(4000, 0.5)), 0.5, 0.05
    end

    test "uses the rank that counts one unseen miss" do
      rows = fn n -> for m <- 1..n, do: %{value: -m, mean: 0, variance: 1} end
      half = fn n, alpha -> half(rows.(n), alpha) end

      assert_in_delta half.(9, 0.2), 8, 1.0e-9
      assert_in_delta half.(4, 0.2), 4, 1.0e-9
      assert_in_delta half.(19, 0.05), 19, 1.0e-9
      assert_in_delta half.(39, 0.05), 38, 1.0e-9
      assert half.(3, 0.2) == nil
      assert half.(18, 0.05) == nil
    end

    test "returns nil for too few results" do
      assert EventBacktest.range_scale(results(29, 1.0)) == nil
      assert EventBacktest.range_scale(results(30, 1.0))
      assert EventBacktest.range_scale([]) == nil
    end

    test "forecast/3 applies it to the range and to nothing else" do
      history = [%{value: 1.0}, %{value: 2.0}]
      plain = EventForecast.forecast(history, %{}, @settings)
      wide = EventForecast.forecast(history, %{}, [range_scale: 2] ++ @settings)

      assert_in_delta wide.upper - wide.mean, 2 * (plain.upper - plain.mean), 1.0e-12
      assert_in_delta wide.mean - wide.lower, 2 * (plain.mean - plain.lower), 1.0e-12
      assert Map.drop(wide, [:lower, :upper]) == Map.drop(plain, [:lower, :upper])
    end
  end

  describe "check_ranges/2" do
    test "matches correcting each result by hand from the results known by then" do
      rows = results(80, 1.5)
      check = EventBacktest.check_ranges(rows, alpha: 0.2, min_count: 20)

      by_hand =
        for r <- rows,
            known = Enum.filter(rows, &(&1.time <= r.cutoff)),
            scale = EventBacktest.range_scale(known, alpha: 0.2, min_count: 20),
            do: {r.value, scale * BstsNx.Utils.z_score(0.2)}

      n = length(by_hand)
      assert check.count == n and n == 56
      share = fn f -> Enum.count(by_hand, f) / n end
      assert_in_delta check.corrected.held, share.(fn {v, h} -> abs(v) <= h end), 1.0e-12
      assert_in_delta check.corrected.below, share.(fn {v, h} -> v < -h end), 1.0e-12
      assert_in_delta check.corrected.above, share.(fn {v, h} -> v > h end), 1.0e-12
    end

    test "shows ranges that were too narrow being put right" do
      check = EventBacktest.check_ranges(results(3000, 2.0), alpha: 0.2)

      assert check.uncorrected.held < 0.55
      assert_in_delta check.corrected.held, 0.8, 0.04
      assert_in_delta check.corrected.width / check.uncorrected.width, 2.0, 0.2
      assert_in_delta check.uncorrected.width, 2 * 1.2816, 1.0e-3

      total = check.corrected.held + check.corrected.below + check.corrected.above
      assert_in_delta total, 1.0, 1.0e-12
    end

    test "groups get their own correction, or everyone's while theirs are few" do
      rows =
        Enum.map(results(1500, 1.0), &Map.put(&1, :kind, :calm)) ++
          Enum.map(results(1500, 3.0, seed: 8), &Map.put(&1, :kind, :wild)) ++
          Enum.map(results(10, 1.0, start: 1500), &Map.put(&1, :kind, :rare))

      %{by_group: g} = EventBacktest.check_ranges(rows, alpha: 0.2, group: & &1.kind)
      assert_in_delta g.calm.corrected.held, 0.8, 0.05
      assert_in_delta g.wild.corrected.held, 0.8, 0.05
      assert g.wild.corrected.width > 2.5 * g.calm.corrected.width
      assert g.rare.count == 10
      assert g.rare.corrected.width > 1.5 * g.calm.corrected.width

      together = EventBacktest.check_ranges(rows, alpha: 0.2)
      assert Map.keys(together.by_group) == [:all]
    end

    test "earlier results can be learned from without being checked" do
      rows = Enum.map(results(200, 1.5), &Map.put(&1, :kind, rem(&1.time, 2)))
      opts = [alpha: 0.2, group: & &1.kind]
      all = EventBacktest.check_ranges(rows, opts)
      late = EventBacktest.check_ranges(rows, [from: 151] ++ opts)

      assert late.count == 50
      assert late.by_group[0].count == 25
      held = fn check -> round(check.corrected.held * check.count) end
      upto_150 = EventBacktest.check_ranges(Enum.filter(rows, &(&1.time <= 150)), opts)
      assert held.(all) == held.(late) + held.(upto_150)
    end

    test "with too few results there is nothing to compare" do
      assert EventBacktest.check_ranges([]) ==
               %{count: 0, uncorrected: nil, corrected: nil, by_group: %{}}

      empty = %{count: 0, uncorrected: nil, corrected: nil}

      assert EventBacktest.check_ranges(results(20, 1.0)) ==
               Map.put(empty, :by_group, %{all: empty})
    end
  end

  test "says what is wrong with the input" do
    events = [%{time: 1, value: 1.0}, %{time: 2, value: 1.0}]
    run = fn events, opts -> EventBacktest.run(events, @settings, opts) end

    assert_raise ArgumentError, ~r/:lead must be a number above zero/, fn -> run.(events, []) end
    assert_raise ArgumentError, ~r/:lead must be/, fn -> run.(events, lead: 0) end
    assert_raise ArgumentError, ~r/unknown options/, fn -> run.(events, lead: 1, leed: 1) end

    assert_raise ArgumentError, ~r/item 1 needs a :time/, fn -> run.([%{value: 1.0}], lead: 1) end

    assert_raise ArgumentError, ~r/all numbers or all dates/, fn ->
      run.([%{time: ~D[2026-01-01], value: 1.0} | events], lead: 1)
    end

    assert_raise ArgumentError, ~r/whole number of days/, fn ->
      run.([%{time: ~D[2026-01-01], value: 1.0}], lead: 1.5)
    end

    assert_raise ArgumentError, ~r/result 1 needs/, fn ->
      EventBacktest.range_scale([%{value: 1.0, mean: 1.0, variance: 0.0}])
    end

    assert_raise ArgumentError, ~r/needs a :cutoff/, fn ->
      EventBacktest.check_ranges([%{value: 1.0, mean: 1.0, variance: 1.0, time: 1}])
    end

    assert_raise ArgumentError, ~r/:range_scale must not be negative/, fn ->
      EventForecast.forecast([], %{}, [level: 1.0, range_scale: -1] ++ @settings)
    end
  end

  defp half(rows, alpha) do
    scale = EventBacktest.range_scale(rows, alpha: alpha, min_count: 0)
    scale && scale * BstsNx.Utils.z_score(alpha)
  end
end
