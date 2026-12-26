defmodule BstsNx.ExperimentPlannerTest do
  use ExUnit.Case, async: true

  alias BstsNx.{Components, ExperimentPlanner, Operational}

  # Drifting level around 100 with fixed, known variances.
  defp drift_spec(opts \\ []) do
    Components.local_level_spec(
      Keyword.merge(
        [initial_state: 100.0, initial_cov: 4.0, process_var: 0.05, obs_var: 1.0],
        opts
      )
    )
  end

  # A baseline known exactly, so outcomes are independent unit-variance noise.
  defp known_baseline_spec do
    drift_spec(initial_cov: 0.0, process_var: 0.0)
  end

  defp history(count, seed \\ 7) do
    {values, _} =
      Enum.map_reduce(1..count, {100.0, :rand.seed_s(:exsss, seed)}, fn _, {level, rand} ->
        {a, rand} = :rand.normal_s(rand)
        {b, rand} = :rand.normal_s(rand)
        level = level + :math.sqrt(0.05) * a
        {level + b, {level, rand}}
      end)

    values
  end

  # Level starts from the spec's prior, N(100, 4).
  defp null_series(seed, count) do
    {start, rand} = :rand.normal_s(:rand.seed_s(:exsss, {seed, 99, 5}))

    {values, _} =
      Enum.map_reduce(1..count, {100.0 + 2.0 * start, rand}, fn _, {level, rand} ->
        {a, rand} = :rand.normal_s(rand)
        {b, rand} = :rand.normal_s(rand)
        level = level + :math.sqrt(0.05) * a
        {level + b, {level, rand}}
      end)

    values
  end

  describe "peeking/3" do
    # Repeated significance tests on accumulating normal data at a nominal 5%
    # level: Armitage, McPherson and Rowe (1969) for the rates, Pocock (1977)
    # for the thresholds that restore 5%.
    for {looks, rate, threshold} <- [{5, 0.142, 2.413}, {10, 0.193, 2.555}] do
      test "matches published repeated-testing results for #{looks} looks" do
        result =
          ExperimentPlanner.peeking(known_baseline_spec(), 5,
            looks: 1..unquote(looks),
            sims: 6000,
            day_limit: nil
          )

        assert_in_delta result.final_look_rate, 0.05, 0.012
        assert_in_delta result.any_look_rate, unquote(rate), 4 * result.any_look_rate_se
        assert_in_delta result.adjusted_z, unquote(threshold), 0.08
        assert result.interval_z == result.adjusted_z
        assert result.earliest_alarm == 1
      end
    end

    test "each single look is calibrated when the model is right, and any-look only grows" do
      result = ExperimentPlanner.peeking(drift_spec(), 40, looks: [1, 7, 14, 28], sims: 3000)

      for row <- result.looks, do: assert_in_delta(row.single_look_rate, 0.05, 0.016)

      any = Enum.map(result.looks, & &1.any_look_rate)
      assert any == Enum.sort(any)
      assert hd(any) == hd(result.looks).single_look_rate
      assert result.any_look_rate > 2 * result.alpha
    end

    test "is calibrated for a multi-dimensional state" do
      spec =
        Components.local_linear_trend_spec(
          initial_level: 100.0,
          var_level: 0.05,
          var_slope: 0.001,
          initial_cov_slope: 0.01
        )
        |> Components.compose_specs(Components.seasonal_spec(4, process_var: 0.01))

      result = ExperimentPlanner.peeking(spec, 30, looks: [6], sims: 2000)
      assert_in_delta result.any_look_rate, 0.05, 0.02
    end

    test "draws are reproducible and depend on the seed" do
      run = &ExperimentPlanner.peeking(drift_spec(), 20, looks: 1..5, sims: 200, seed: &1)
      assert run.(1) == run.(1)
      assert run.(1).adjusted_z != run.(2).adjusted_z
    end

    test "refitting runs on every simulated pre-period" do
      result =
        ExperimentPlanner.peeking(drift_spec(), 15,
          looks: 1..3,
          sims: 4,
          refit: [num_samples: 6, burn_in: 2]
        )

      known = ExperimentPlanner.peeking(drift_spec(), 15, looks: 1..3, sims: 4)
      assert result.sims == 4
      assert result.adjusted_z != known.adjusted_z
    end
  end

  describe "plan/3" do
    test "reports the same uncertainty and history check as Operational" do
      history = history(40)
      spec = drift_spec()
      plan = ExperimentPlanner.plan(history, spec, effect: 1.0, durations: [3, 10], sims: 10)

      for row <- plan.rows do
        d = row.duration
        prepared = Operational.prepare(spec, {1, 40}, {41, 40 + d})
        forecast = Operational.forecast(prepared, history ++ List.duplicate(0.0, d))
        assert_in_delta row.sd, forecast.summary.cumulative_effect.sd, 1.0e-9
      end

      # Second half of 40 observations: starts 30 and 20 for ten-period windows.
      assert [%{history_check: %{windows: 6}}, %{history_check: %{windows: 2} = check}] =
               plan.rows

      z_scores =
        for start <- [30, 20] do
          prepared = Operational.prepare(spec, {1, start}, {start + 1, start + 10})
          effect = Operational.forecast(prepared, history).summary.cumulative_effect
          effect.mean / effect.sd
        end

      expected = :math.sqrt(Enum.sum_by(z_scores, &(&1 * &1)) / 2)
      assert_in_delta check.z_rms, expected, 1.0e-9
    end

    test "simulated detection agrees with theory when the model is right" do
      plan =
        ExperimentPlanner.plan(history(40), drift_spec(),
          lift: 0.015,
          durations: [4, 7, 14],
          sims: 3000
        )

      for row <- plan.rows do
        assert_in_delta row.detection_rate, row.theoretical_power, 0.04
        assert_in_delta row.false_alarm_rate, 0.05, 0.016
      end
    end

    test "the minimum detectable effect is detected at the requested power" do
      history = history(40)
      opts = [durations: [10], power: 0.8, sims: 3000]
      %{rows: [row]} = ExperimentPlanner.plan(history, drift_spec(), [effect: 1.0] ++ opts)

      %{rows: [at_minimum]} =
        ExperimentPlanner.plan(
          history,
          drift_spec(),
          [effect: -row.minimum_detectable.effect] ++ opts
        )

      assert_in_delta at_minimum.theoretical_power, 0.8, 1.0e-4
      assert_in_delta at_minimum.detection_rate, 0.8, 0.03

      %{rows: [by_lift]} =
        ExperimentPlanner.plan(
          history,
          drift_spec(),
          [lift: row.minimum_detectable.lift] ++ opts
        )

      assert_in_delta by_lift.theoretical_power, 0.8, 1.0e-4
    end

    test "recommends the shortest sufficient duration, or says why there is none" do
      plan = &ExperimentPlanner.plan(history(40), &1, [durations: [14, 2, 7], sims: 500] ++ &2)

      assert %{recommendation: {:run, 7}, rows: rows} = plan.(drift_spec(), effect: 2.2)
      assert [%{duration: 2} = two, %{duration: 7} = seven, %{duration: 14} = fourteen] = rows
      assert two.detection_rate < 0.8 and seven.detection_rate >= 0.8

      # With a drifting level, waiting longer eventually loses power.
      assert fourteen.theoretical_power < seven.theoretical_power

      assert plan.(drift_spec(), effect: 0.01).recommendation == :underpowered

      # The analysis believes the level barely moves; the simulated world drifts.
      wrong =
        plan.(drift_spec(process_var: 1.0e-4), effect: 5.0, truth: drift_spec(process_var: 1.0))

      assert wrong.recommendation == :false_alarms_too_high
      assert List.last(wrong.rows).false_alarm_rate > 0.2
    end

    test "the history check exposes a model that understates uncertainty" do
      history = for i <- 1..80, do: 100.0 + 5.0 * :math.sin(i / 5)
      spec = drift_spec(process_var: 1.0e-4)
      %{rows: [row]} = ExperimentPlanner.plan(history, spec, lift: 0.05, durations: [5], sims: 10)

      assert row.history_check.windows == 8
      assert row.history_check.z_rms > 2.0
    end

    test "leaves the history check empty when no window fits" do
      %{rows: [row]} =
        ExperimentPlanner.plan(history(10), drift_spec(), effect: 1.0, durations: [9], sims: 10)

      assert row.history_check == %{windows: 0, false_alarms: 0, z_rms: nil}
    end

    test "uses future control values from a time-varying schedule" do
      controls = for i <- 1..50, do: [:math.sin(i / 3)]

      spec =
        Components.compose_specs(
          drift_spec(),
          Components.regression_spec(Nx.tensor(controls), var_beta: 1.0e-4)
        )

      assert %{rows: [_]} =
               ExperimentPlanner.plan(history(40), spec, effect: 1.0, durations: [10], sims: 20)

      assert_raise ArgumentError, ~r/must cover period/, fn ->
        ExperimentPlanner.plan(history(40), spec, effect: 1.0, durations: [11], sims: 20)
      end

      fitted = ExperimentPlanner.calibrate(history(40), spec, num_samples: 5)
      assert fitted.h == spec.h
      assert length(fitted.q_specs) == 2
    end
  end

  describe "monitoring" do
    test "the adjusted threshold holds false alarms at alpha on fresh data" do
      peeking = ExperimentPlanner.peeking(drift_spec(), 30, looks: 1..10, sims: 4000)

      # Null series from an independent generator, not the planner's own.
      alarms =
        Enum.count(1..600, fn seed ->
          {pre, post} = seed |> null_series(40) |> Enum.split(30)
          ExperimentPlanner.monitor(pre, post, drift_spec(), peeking).status == :effect_detected
        end)

      # Four standard errors around 5%; daily checks at 1.96 give well over 10%.
      assert peeking.any_look_rate > 0.12
      assert_in_delta alarms / 600, 0.05, 0.036
    end

    test "monitoring costs detection when evidence accumulates steadily" do
      # An effect that a single test after ten periods detects 80% of the time.
      effect = 2.8016 / :math.sqrt(10)

      %{monitored: monitored} =
        ExperimentPlanner.peeking(known_baseline_spec(), 5,
          looks: 1..10,
          sims: 4000,
          effect: effect
        )

      assert_in_delta monitored.final_look_detection_rate, 0.8, 0.03
      assert monitored.detection_rate < monitored.final_look_detection_rate - 0.05
      assert monitored.mean_look < 8
    end

    test "monitoring can beat one late check when the baseline drifts" do
      peek = &ExperimentPlanner.peeking(drift_spec(), 40, looks: 1..28, sims: 3000, effect: &1)
      up = peek.(2.2)

      assert up.monitored.detection_rate > up.monitored.final_look_detection_rate + 0.05
      assert up.monitored.mean_look < 10
      assert_in_delta peek.(-2.2).monitored.detection_rate, up.monitored.detection_rate, 0.05
      assert ExperimentPlanner.peeking(drift_spec(), 40, looks: 1..2, sims: 5).monitored == nil
    end

    test "reports progress, stops at the first crossing, and matches Operational" do
      history = history(40)
      spec = drift_spec()

      peeking =
        ExperimentPlanner.peeking(spec, 40, looks: [2, 4, 6], sims: 500, day_limit: nil)

      monitor = &ExperimentPlanner.monitor(history, &1, spec, peeking)
      prepared = Operational.prepare(spec, {1, 40}, {41, 46})
      flat = Operational.forecast(prepared, history ++ List.duplicate(0.0, 6)).summary.baseline

      assert monitor.([]) == %{status: :continue, looks: [], next_look: 2}
      assert monitor.(Enum.take(flat, 1)).looks == []

      assert %{status: :continue, looks: [%{look: 2}], next_look: 4} =
               monitor.(Enum.take(flat, 3))

      assert %{status: :no_effect_detected, next_look: nil, looks: looks} = monitor.(flat)
      assert Enum.map(looks, & &1.look) == [2, 4, 6]

      for sign <- [1, -1] do
        outcomes = Enum.with_index(flat, fn y, i -> if i < 2, do: y, else: y + sign * 20.0 end)
        assert %{status: :effect_detected, next_look: nil, looks: looks} = monitor.(outcomes)
        assert [%{look: 2}, %{look: 4} = stopped] = looks

        expected =
          Operational.prepare(spec, {1, 40}, {41, 44})
          |> Operational.forecast(history ++ Enum.take(outcomes, 4))
          |> get_in([:summary, :cumulative_effect])

        assert_in_delta stopped.effect, expected.mean, 1.0e-9
        assert_in_delta stopped.sd, expected.sd, 1.0e-9
        assert_in_delta stopped.upper - stopped.effect, peeking.adjusted_z * stopped.sd, 1.0e-9
      end

      assert_raise ArgumentError, ~r/simulated for 40/, fn ->
        ExperimentPlanner.monitor(tl(history), [1.0], spec, peeking)
      end

      assert_raise ArgumentError, ~r/outcomes must contain only numbers/, fn ->
        monitor.([1.0, nil])
      end
    end
  end

  describe "unusual days" do
    test "one extreme day does not raise the alarm, but a lasting change does" do
      {pre, quiet} = 3 |> null_series(44) |> Enum.split(30)
      design = [looks: 1..14, sims: 2000]
      guarded = ExperimentPlanner.peeking(drift_spec(), 30, design)
      unguarded = ExperimentPlanner.peeking(drift_spec(), 30, [day_limit: nil] ++ design)
      status = &ExperimentPlanner.monitor(pre, &1, drift_spec(), &2).status

      assert guarded.day_limit == 2.0
      assert guarded.interval_z == unguarded.adjusted_z
      assert status.(quiet, guarded) == :no_effect_detected

      for day <- [0, 4], jump <- [-30.0, 30.0] do
        storm = List.update_at(quiet, day, &(&1 + jump))
        assert status.(storm, unguarded) == :effect_detected
        assert status.(storm, guarded) == :no_effect_detected
      end

      # A huge effect alarms at the first look that allows it, in both directions.
      assert guarded.earliest_alarm in 2..4

      for change <- [-30.0, 30.0] do
        result =
          ExperimentPlanner.monitor(pre, Enum.map(quiet, &(&1 + change)), drift_spec(), guarded)

        assert result.status == :effect_detected
        assert List.last(result.looks).look == guarded.earliest_alarm
        assert List.last(result.looks).score * change > 0
      end
    end

    test "the limit costs little detection when no day is unusual" do
      detection = fn limit ->
        ExperimentPlanner.peeking(drift_spec(), 40,
          looks: 1..28,
          sims: 3000,
          effect: 1.8,
          day_limit: limit
        ).monitored.detection_rate
      end

      assert detection.(nil) > 0.4 and detection.(nil) < 0.95
      assert detection.(2.0) > detection.(nil) - 0.05
    end

    test "never leaves a design in which no effect could be detected" do
      # One look, so no evidence can build up beyond the limit.
      design = [looks: [1], alpha: 0.01, sims: 2000]
      result = ExperimentPlanner.peeking(drift_spec(), 30, design)
      assert result.day_limit == nil
      assert result.adjusted_z == result.interval_z
      assert result.earliest_alarm == 1

      assert_raise ArgumentError, ~r/no effect could raise the alarm/, fn ->
        ExperimentPlanner.peeking(drift_spec(), 30, [day_limit: 2.0] ++ design)
      end

      # Forecast errors that are almost the same on every day.
      drifting = drift_spec(process_var: 50.0, obs_var: 0.01)

      for alpha <- [0.05, 0.01] do
        peeking = ExperimentPlanner.peeking(drifting, 30, looks: 1..7, alpha: alpha, sims: 2000)
        history = List.duplicate(100.0, 30)
        outcomes = List.duplicate(1.0e6, 7)

        assert ExperimentPlanner.monitor(history, outcomes, drifting, peeking).status ==
                 :effect_detected
      end
    end

    test "ignored periods change nothing, whatever they hold" do
      {pre, post} = 5 |> null_series(40) |> Enum.split(30)
      # Two days of history, then days 1 and 4 of the intervention.
      ignore = [10, 30, 31, 34]

      peeking =
        ExperimentPlanner.peeking(drift_spec(), 30, looks: 1..10, sims: 500, ignore: ignore)

      spoil = fn values, positions, value ->
        Enum.reduce(positions, values, &List.replace_at(&2, &1 - 1, value))
      end

      run = fn value ->
        pre = spoil.(pre, [10, 30], value)
        fitted = ExperimentPlanner.calibrate(pre, drift_spec(), ignore: ignore, num_samples: 20)
        {fitted, ExperimentPlanner.monitor(pre, spoil.(post, [1, 4], value), fitted, peeking)}
      end

      assert {_, %{looks: [first, second, third, fourth | _]}} = result = run.(nil)
      assert run.(1.0e9) == result
      assert {first.effect, first.sd, first.score} == {0.0, 0.0, 0.0}
      assert second.sd > 0.0
      assert_in_delta fourth.effect, third.effect, 1.0e-9
      assert_in_delta fourth.sd, third.sd, 1.0e-9
      assert peeking.earliest_alarm > 2
    end

    test "ignoring the start of the history matches a shorter history" do
      # Ignoring the start of the history leaves only the prior state to differ.
      flat = drift_spec(process_var: 0.0, initial_cov: 1.0e8)
      design = [looks: [3], sims: 500, day_limit: nil]
      full = ExperimentPlanner.peeking(flat, 20, [ignore: 1..10] ++ design)
      short = ExperimentPlanner.peeking(flat, 10, design)
      history = history(20)
      outcomes = [101.0, 102.0, 103.0]

      [a] = ExperimentPlanner.monitor(history, outcomes, flat, full).looks
      [b] = ExperimentPlanner.monitor(Enum.drop(history, 10), outcomes, flat, short).looks
      assert_in_delta a.effect, b.effect, 1.0e-4
      assert_in_delta a.sd, b.sd, 1.0e-4
    end

    test "refitting accepts ignored periods" do
      result =
        ExperimentPlanner.peeking(drift_spec(), 15,
          looks: 1..3,
          sims: 4,
          ignore: [4, 17],
          refit: [num_samples: 6, burn_in: 2]
        )

      assert result.ignore == [4, 17]
      assert result.sims == 4
    end

    test "rejects invalid limits and periods" do
      peek = &ExperimentPlanner.peeking(drift_spec(), 5, [looks: 1..3, sims: 5] ++ &1)
      assert_raise ArgumentError, ~r/day_limit/, fn -> peek.(day_limit: 0) end
      assert_raise ArgumentError, ~r/ignore/, fn -> peek.(ignore: [0]) end
      assert_raise ArgumentError, ~r/every period/, fn -> peek.(ignore: 1..5) end
      assert_raise ArgumentError, ~r/every period/, fn -> peek.(ignore: 6..8) end

      assert_raise ArgumentError, ~r/every period/, fn ->
        ExperimentPlanner.calibrate([1.0, 2.0], drift_spec(), ignore: 1..2)
      end
    end
  end

  describe "calibrate/3" do
    test "moves badly wrong variances toward the data" do
      spec = drift_spec(process_var: 20.0, obs_var: 50.0, prior_shape: 2.0, prior_scale: 0.1)
      fitted = ExperimentPlanner.calibrate(history(150), spec, num_samples: 150)

      assert fitted.obs_var > 0.6 and fitted.obs_var < 1.6
      assert hd(fitted.q_specs).initial < 0.5
      assert fitted == ExperimentPlanner.calibrate(history(150), spec, num_samples: 150)
    end
  end

  test "rejects invalid input" do
    plan = fn opts -> ExperimentPlanner.plan(history(10), drift_spec(), opts) end

    assert_raise ArgumentError, ~r/exactly one/, fn -> plan.([]) end
    assert_raise ArgumentError, ~r/exactly one/, fn -> plan.(lift: 0.1, effect: 1.0) end
    assert_raise ArgumentError, ~r/exactly one/, fn -> plan.(effect: 0) end
    assert_raise ArgumentError, ~r/power/, fn -> plan.(effect: 1.0, power: 0.5) end
    assert_raise ArgumentError, ~r/durations/, fn -> plan.(effect: 1.0, durations: []) end
    assert_raise ArgumentError, ~r/durations/, fn -> plan.(effect: 1.0, durations: [0]) end
    assert_raise ArgumentError, ~r/alpha/, fn -> plan.(effect: 1.0, alpha: 0) end

    assert_raise ArgumentError, ~r/unknown options: \[:sim\]/, fn ->
      plan.(effect: 1.0, sim: 5)
    end

    assert_raise ArgumentError, ~r/effect must be/, fn ->
      ExperimentPlanner.peeking(drift_spec(), 5, effect: 0)
    end

    assert_raise ArgumentError, ~r/refit/, fn -> plan.(effect: 1.0, refit: 5) end

    assert_raise ArgumentError, ~r/positive forecast baseline/, fn ->
      ExperimentPlanner.plan(Enum.map(history(10), &(-&1)), drift_spec(), lift: 0.1)
    end

    assert_raise ArgumentError, ~r/impute/, fn ->
      ExperimentPlanner.plan([1.0, nil], drift_spec(), effect: 1.0)
    end

    slab = Components.regression_spec(Nx.iota({10, 2}), mode: :spike_and_slab)
    assert_raise ArgumentError, ~r/spike-and-slab/, fn -> ExperimentPlanner.peeking(slab, 5) end
  end
end

defmodule BstsNx.ExperimentPlanningExampleTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureIO

  test "the example plans both designs and reports the cost of daily checks" do
    path = Path.expand("../../examples/experiment_planning.exs", __DIR__)
    output = capture_io(fn -> Code.eval_file(path) end)

    assert output =~ "Without a control: "
    assert output =~ "With a control market: "
    assert length(Regex.scan(~r/when checked daily/, output)) == 2
  end
end
