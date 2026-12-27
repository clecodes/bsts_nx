defmodule BstsNx.EffectVerdictTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias BstsNx.EffectVerdict

  doctest BstsNx.EffectVerdict

  @change ~D[2025-06-02]
  @history_days 454
  # log(1.1), the band for a smallest effect of 10%
  @upper :math.log(1.1)
  @lower :math.log(0.9)

  # ---------------------------------------------------------------------------
  # Data and a deterministic stand-in for the MCMC fit
  # ---------------------------------------------------------------------------

  # Positive daily values around 100 with a weekly pattern and multiplicative
  # noise, from `from` days before the change to 27 days after it.
  defp series(opts \\ []) do
    noise = Keyword.get(opts, :noise, 0.02)
    from = Keyword.get(opts, :from, @history_days)
    shape = Keyword.get(opts, :shape, fn _offset -> 0.0 end)

    {pairs, _} =
      Enum.map_reduce(-from..27, :rand.seed_s(:exsss, Keyword.get(opts, :seed, 1)), fn i, rand ->
        {z, rand} = :rand.normal_s(rand)
        day = Date.add(@change, i)
        weekly = 0.1 * :math.sin(2 * :math.pi() * Date.day_of_week(day) / 7)
        {{day, 100.0 * :math.exp(weekly + noise * z + shape.(i))}, rand}
      end)

    Map.new(pairs)
  end

  # Observation variance from what day-of-week means leave over, and next to no
  # drift.
  defp fit(values, spec, _opts) do
    residuals =
      values
      |> Enum.with_index()
      |> Enum.reject(fn {value, _} -> is_nil(value) end)
      |> Enum.group_by(fn {_, i} -> rem(i, 7) end, &elem(&1, 0))
      |> Enum.flat_map(fn {_, group} ->
        mean = Enum.sum(group) / length(group)
        Enum.map(group, &(&1 - mean))
      end)

    obs_var = Enum.sum_by(residuals, &(&1 * &1)) / (length(residuals) - 7)

    %{spec | obs_var: obs_var, q_specs: Enum.map(spec.q_specs, &%{&1 | initial: 1.0e-8})}
  end

  defp plan_for(series, opts \\ [], settings \\ []) do
    opts = Keyword.merge([change_date: @change, smallest_effect: 0.10], opts)
    EffectVerdict.check_with(series, opts, Keyword.merge([calibrate: &fit/3], settings))
  end

  defp lift(series, factor) do
    Map.new(series, fn {day, value} ->
      if Date.compare(day, @change) == :lt, do: {day, value}, else: {day, value * factor}
    end)
  end

  defp run(series, opts \\ []), do: series |> plan_for(opts) |> EffectVerdict.evaluate(series)

  # ---------------------------------------------------------------------------
  # Verdicts
  # ---------------------------------------------------------------------------

  describe "verdicts on quiet data" do
    test "no change is no material effect, with a range inside the band" do
      result = run(series())

      assert result.verdict == :no_material_effect
      assert result.reason == nil
      assert result.effect.lower > -0.10 and result.effect.upper < 0.10
      assert result.effect.lower <= result.effect.estimate
      assert result.effect.estimate <= result.effect.upper
      assert result.gate.passed
      assert result.gate.backtests == 8
      assert result.gate.inflation >= 1.0
      assert result.gate.detectable < 0.10
    end

    test "a large rise worked and a large fall harmed" do
      assert %{verdict: :worked, direction: :good} = run(lift(series(), 1.25))
      assert %{verdict: :harmed, direction: :harmful} = run(lift(series(), 0.75))
    end

    test "with good: :down a fall worked and a rise harmed" do
      assert %{verdict: :worked, direction: :good} = run(lift(series(), 0.75), good: :down)
      assert %{verdict: :harmed, direction: :harmful} = run(lift(series(), 1.25), good: :down)
    end

    test "an effect close to the smallest one is not called either way" do
      for factor <- [1.10, 0.90] do
        result = run(lift(series(), factor))
        assert {result.verdict, result.reason} == {:cant_tell, :size_uncertain}
        assert result.settle =~ "separately planned"
      end
    end

    test "an effect at 0.8 of the smallest one is no material effect" do
      assert %{verdict: :no_material_effect, direction: :good} = run(lift(series(), 1.08))
      assert %{verdict: :no_material_effect, direction: :harmful} = run(lift(series(), 0.92))
    end

    test "gives the same answer every time" do
      assert run(series()) == run(series())
    end

    test "units and number types do not change the answer" do
      rounded = Map.new(series(), fn {day, value} -> {day, round(value * 100)} end)

      record = fn values, spec, opts ->
        send(self(), {:seed, opts[:seed]})
        fit(values, spec, opts)
      end

      plans =
        for change <- [& &1, &(&1 * 1.0), &(&1 / 1000)] do
          rounded
          |> Map.new(fn {day, value} -> {day, change.(value)} end)
          |> plan_for([], calibrate: record)
        end

      assert [detectable | others] = Enum.map(plans, & &1.detectable)
      for other <- others, do: assert_in_delta(other, detectable, 1.0e-9)

      {:messages, messages} = Process.info(self(), :messages)
      assert [_] = Enum.uniq(for {:seed, seed} <- messages, do: seed)
    end

    test "accepts a list of date and value pairs" do
      data = series()
      assert run(Enum.to_list(data)) == run(data)
    end

    test "days after day 28 are not used" do
      data = series()
      extended = Map.put(data, Date.add(@change, 28), 1.0e9)
      assert run(extended) == run(data)
    end
  end

  describe "decide/4" do
    test "both claims are about the whole interval" do
      decide = &EffectVerdict.decide(&1, &2, 0.10, :up)

      assert {:worked, nil, :good} = decide.(@upper + 0.02, 0.01)
      assert {:cant_tell, :size_uncertain, :good} = decide.(@upper + 0.02, 0.03)
      assert {:no_material_effect, nil, nil} = decide.(0.0, @upper - 0.001)
      assert {:cant_tell, :inconclusive, nil} = decide.(0.0, @upper + 0.001)
      assert {:harmed, nil, :harmful} = decide.(@lower - 0.02, 0.01)
      assert {:cant_tell, :size_uncertain, :harmful} = decide.(@lower - 0.02, 0.03)
    end

    test "a large estimate with a range reaching below the smallest effect is not success" do
      assert {:cant_tell, :size_uncertain, :good} =
               EffectVerdict.decide(2 * @upper, @upper + 0.01, 0.10, :up)
    end

    property "worked and harmed never claim less than the smallest effect" do
      check all(
              estimate <- float(min: -1.0, max: 1.0),
              half <- float(min: 1.0e-4, max: 1.0),
              good <- member_of([:up, :down])
            ) do
        {verdict, _, _} = EffectVerdict.decide(estimate, half, 0.10, good)
        rise? = estimate - half >= @upper
        fall? = estimate + half <= @lower
        inside? = estimate - half > @lower and estimate + half < @upper

        assert verdict == :no_material_effect == inside?
        assert verdict == :worked == if(good == :up, do: rise?, else: fall?)
        assert verdict == :harmed == if(good == :up, do: fall?, else: rise?)
      end
    end
  end

  # ---------------------------------------------------------------------------
  # Gate
  # ---------------------------------------------------------------------------

  describe "gate" do
    defp declined(series, reason, opts \\ []) do
      plan = plan_for(series, opts)
      result = EffectVerdict.evaluate(plan, series)
      assert {result.verdict, result.reason} == {:cant_tell, reason}
      assert result.effect == nil
      refute result.gate.passed
      assert is_binary(result.settle)
      result
    end

    test "short history says how many more days are needed" do
      result = declined(series(from: 400), :short_history)
      assert result.settle =~ "54 more days"
    end

    test "history that stops well before the change says to come back later" do
      stop = fn n -> Map.filter(series(), fn {day, _} -> Date.diff(day, @change) < -n end) end

      assert declined(stop.(8), :too_early).settle =~ "8 days short"
      assert plan_for(stop.(7)).reason == nil
    end

    test "an absent day and a nil day are the same at both ends of the history" do
      data = series()

      for days <- [1..7, 1..8, 448..454, 447..454] do
        dates = Enum.map(days, &Date.add(@change, -&1))
        absent = Map.drop(data, dates)
        blank = Map.merge(data, Map.new(dates, &{&1, nil}))
        assert plan_for(absent) == plan_for(blank)
      end
    end

    test "values that differ but have equal logs count as constant" do
      e = :math.exp(1.0)

      data =
        Map.new(series(), fn {day, _} ->
          {day, if(rem(Date.to_gregorian_days(day), 2) == 0, do: e, else: e + 4.0e-16)}
        end)

      declined(data, :no_variation)
    end

    test "an absurd backtest error is declined, not raised" do
      plan = plan_for(series())
      stats = %{plan.stats | scores: List.duplicate(1000.0, 4) ++ List.duplicate(-1000.0, 4)}
      judged = EffectVerdict.judge(%{plan | stats: %{stats | sd: 0.5}}, [])
      assert judged.reason == :unstable_history
    end

    test "too many missing or ignored days" do
      data = series()

      scattered =
        for i <- 1..454//9, reduce: data, do: (acc -> Map.delete(acc, Date.add(@change, -i)))

      declined(scattered, :missing_history)

      run_of_eight =
        for i <- 100..107, reduce: data, do: (acc -> Map.put(acc, Date.add(@change, -i), nil))

      declined(run_of_eight, :missing_history)

      declined(data, :missing_history, ignore: Enum.map(100..107, &Date.add(@change, -&1)))
    end

    test "a zero in the history" do
      declined(Map.put(series(), Date.add(@change, -30), 0), :non_positive_history)
    end

    test "a constant stretch" do
      declined(series(noise: 0.0, shape: fn _ -> 0.0 end) |> flatten(), :no_variation)
    end

    defp flatten(data), do: Map.new(data, fn {day, _} -> {day, 5.0} end)

    test "noise too large for the smallest effect, without suggesting a larger one" do
      result = declined(series(noise: 0.3), :too_noisy)
      assert result.gate.detectable > 0.10
      refute result.settle =~ ~r/raise|larger smallest|bigger effect/i
    end

    test "a level that keeps jumping" do
      jumps = fn i -> if rem(div(i + 1000, 28), 2) == 0, do: 0.06, else: -0.06 end
      declined(series(shape: jumps), :unstable_history)
    end

    test "something a year ago that the model misses" do
      bump = fn i -> if i in -364..-337, do: 0.2, else: 0.0 end
      declined(series(shape: bump), :seasonal_history)
    end

    test "a steady rise or fall" do
      for slope <- [0.001, -0.001] do
        declined(series(shape: &(slope * &1)), :trending_history)
      end
    end

    test "gaps at the first day of a training block are handled" do
      data =
        for i <- [90, 118, 454], reduce: series() do
          acc -> Map.put(acc, Date.add(@change, -i), nil)
        end

      assert run(data).verdict == :no_material_effect
    end

    property "outcomes never change the plan" do
      data = series()
      history = Map.filter(data, fn {day, _} -> Date.compare(day, @change) == :lt end)
      plan = plan_for(history)

      check all(
              outcomes <-
                list_of(one_of([constant(nil), integer(-5..10_000)]), length: 28),
              max_runs: 10
            ) do
        changed =
          outcomes
          |> Enum.with_index()
          |> Enum.reduce(history, fn {value, i}, acc ->
            Map.put(acc, Date.add(@change, i), value)
          end)

        assert plan_for(changed) == plan
      end
    end
  end

  # ---------------------------------------------------------------------------
  # After the outcomes
  # ---------------------------------------------------------------------------

  describe "outcomes" do
    test "before day 28 it is too early" do
      data = Map.filter(series(), fn {day, _} -> Date.diff(day, @change) < 27 end)
      result = data |> plan_for() |> EffectVerdict.evaluate(data)

      assert {result.verdict, result.reason} == {:cant_tell, :too_early}
      assert result.settle =~ Date.to_iso8601(Date.add(@change, 27))
      assert result.gate.passed
    end

    test "empty rows for days still to come do not end the wait" do
      padded =
        Map.new(series(), fn {day, v} -> {day, if(Date.diff(day, @change) < 26, do: v)} end)

      assert run(padded).reason == :too_early
      # A later value shows that the missing days are gaps.
      assert run(Map.put(padded, Date.add(@change, 28), 100.0)).verdict == :no_material_effect
    end

    test "two missing days are tolerated and three are not" do
      data = series()
      drop = fn n -> Enum.reduce(1..n, data, &Map.put(&2, Date.add(@change, &1), nil)) end
      plan = plan_for(data)

      assert EffectVerdict.evaluate(plan, drop.(2)).verdict == :no_material_effect
      result = EffectVerdict.evaluate(plan, drop.(3))
      assert {result.verdict, result.reason} == {:cant_tell, :missing_outcomes}
      assert result.gate.passed
    end

    test "a zero outcome is not analysed, and possible harm is mentioned" do
      data = Map.put(series(), Date.add(@change, 3), 0)
      result = run(data)

      assert {result.verdict, result.reason} == {:cant_tell, :zeros_after_change}
      assert result.settle =~ "harm"
    end

    test "days named in advance are left out" do
      day = Date.add(@change, 3)
      data = Map.put(series(), day, 1.0e6)

      assert run(data, ignore: [day]).verdict == :no_material_effect
    end
  end

  describe "options" do
    test "are validated" do
      data = series()

      for opts <- [
            [smallest_effect: 0],
            [smallest_effect: 1.0],
            [smallest_effect: nil],
            [change_date: "2025-06-02"],
            [good: :sideways],
            [seed: 1],
            [ignore: [1]],
            [ignore: Enum.map(0..7, &Date.add(@change, &1))]
          ] do
        assert_raise ArgumentError, fn -> plan_for(data, opts) end
      end

      assert_raise ArgumentError, fn -> EffectVerdict.check(data, smallest_effect: 0.1) end
      assert_raise ArgumentError, fn -> plan_for([{@change, 1}, {@change, 2}]) end
      assert_raise ArgumentError, fn -> plan_for(%{~D[2025-01-01] => "1"}) end
    end
  end

  test "measures the effect as ExperimentPlanner.monitor/4 does" do
    history = Enum.map(1..90, &:math.sin(&1 / 3))
    outcomes = Enum.map(1..28, &(:math.sin((&1 + 90) / 3) + 0.5))
    spec = EffectVerdict.model(history)
    ignore = [95]

    direct = BstsNx.ExperimentPlanner.forecast_effect(history, outcomes, spec, ignore)

    peeking =
      BstsNx.ExperimentPlanner.peeking(spec, 90, looks: [28], sims: 20, ignore: ignore)

    [look] =
      BstsNx.ExperimentPlanner.monitor(history, outcomes, spec, peeking).looks

    assert direct.counted == 27
    assert_in_delta direct.effect, look.effect, 1.0e-9
    assert_in_delta direct.sd, look.sd, 1.0e-9
  end

  test "the fitted model reaches the same verdicts" do
    data = series()
    opts = [change_date: @change, smallest_effect: 0.10]
    plan = EffectVerdict.check_with(data, opts, num_samples: 40)

    assert plan.reason == nil
    assert EffectVerdict.evaluate(plan, lift(data, 1.3)).verdict == :worked
    assert EffectVerdict.evaluate(plan, lift(data, 0.7)).verdict == :harmed
  end

  @tag :slow
  test "the public functions decline a trending series with the fitted model" do
    data = series(shape: &(0.002 * &1))
    plan = EffectVerdict.check(data, change_date: @change, smallest_effect: 0.10)

    assert plan.reason in [:trending_history, :unstable_history, :too_noisy]
  end
end
