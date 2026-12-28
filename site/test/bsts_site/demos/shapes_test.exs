defmodule BstsSite.Demos.ShapesTest do
  @moduledoc """
  Shape-contract tests: one test per analysis-bearing demo module, asserting
  the exact keys, list lengths, and finiteness the LiveView templates and
  chart-prep code consume. These fail in CI when a library return-map shape
  drifts out from under the site.

  `Gibbs` (`gibbs_test.exs`) and `Scenarios` (`scenarios_test.exs` +
  `Scenarios.hero/2` determinism in `default_cache_test.exs`) already have
  their own shape coverage and are not duplicated here. `Limiter` and
  `Params` are plain utilities, out of scope per the plan.
  """

  use ExUnit.Case, async: true

  alias BstsSite.Demos.{
    Anomaly,
    Calibration,
    Compose,
    Counterfactual,
    Demand,
    Diagnostics,
    Hero,
    Hindsight,
    KalmanTuner,
    Marketing,
    NoiseQuiz,
    PlaceStudy,
    Policy,
    Speed,
    Tv
  }

  defp finite?(value) when is_number(value),
    do: value == value and value not in [:infinity, :neg_infinity]

  defp finite?(_value), do: false

  describe "Anomaly.run/2" do
    test "returns the shape the anomaly page consumes" do
      result = Anomaly.run(Anomaly.default_anomalies(), Anomaly.default_alpha())
      window = Anomaly.window_hours()

      assert length(result.predicted) == window
      assert length(result.band_lower) == window
      assert length(result.band_upper) == window
      assert length(result.z_scores) == window
      assert length(result.scores) == window
      assert length(result.observations) == Anomaly.history_hours() + window

      assert Enum.all?(result.predicted, &finite?/1)
      assert Enum.all?(result.band_lower, &finite?/1)
      assert Enum.all?(result.band_upper, &finite?/1)
      assert finite?(result.tolerance_ms)
      assert finite?(result.expected_false_alarms)

      assert %{elapsed_ms: _, method_used: _, fit_ms: _, score_ms: _} = result.execution
      assert is_list(result.flagged_hours)
      assert is_list(result.hits)
      assert is_list(result.misses)
      assert is_list(result.false_alarms)
    end
  end

  describe "Calibration.run_sweep/1" do
    @tag :slow
    test "returns the per-case coverage shape the calibration page consumes" do
      sweep = Calibration.series() |> Calibration.run_sweep()

      assert length(sweep.cases) == length(Calibration.lifts())

      for c <- sweep.cases do
        assert %{lift: _, truth: _, mean: mean, lower: lower, upper: upper, covered?: covered} =
                 c

        assert finite?(mean)
        assert finite?(lower)
        assert finite?(upper)
        assert is_boolean(covered)
      end

      assert is_integer(sweep.covered_count)
      assert is_boolean(sweep.placebo_straddles?)
      assert %{elapsed_ms: _, method_used: _} = sweep.execution
    end
  end

  describe "Compose.build/3" do
    test "returns the composed-spec shape the compose page consumes, for every trend" do
      for trend <- Compose.trend_choices() do
        demo = Compose.build(trend, :none, :none)

        assert is_list(demo.f_matrix)
        assert length(demo.f_matrix) == demo.state_dim
        assert Enum.all?(demo.f_matrix, &(length(&1) == demo.state_dim))
        assert length(demo.blocks) == length(demo.part_labels)
        assert %{method_used: :compose_specs, elapsed_ms: elapsed} = demo.execution
        assert finite?(elapsed)
      end
    end

    test "seasonality and regression grow state_dim, q_count, and h_steps" do
      base = Compose.build(:local_level, :none, :none)
      full = Compose.build(:local_level, 4, :two_controls)

      assert full.state_dim > base.state_dim
      assert full.q_count > base.q_count
      assert full.time_varying_h? == true
      assert base.time_varying_h? == false
    end
  end

  describe "Counterfactual.fit/1 and stats/2" do
    @tag :slow
    test "return the spaghetti and interval shapes the counterfactual page consumes" do
      fit = Counterfactual.fit(10)

      assert length(fit.spaghetti) == Counterfactual.spaghetti_count()
      assert Enum.all?(fit.spaghetti, &(length(&1) == Counterfactual.n_post()))
      assert length(fit.mean_counterfactual) == Counterfactual.n_post()
      assert length(fit.cumulative_draws) == fit.num_draws
      assert fit.num_draws == Counterfactual.num_samples()
      assert %{method_used: :scalar_gibbs_mcmc, elapsed_ms: elapsed} = fit.execution
      assert finite?(elapsed)

      stats = Counterfactual.stats(fit.result, 0.05)
      assert %{lower: lower, upper: upper, mean: mean} = stats.cumulative
      assert finite?(mean)
      assert finite?(lower)
      assert finite?(upper)
      assert is_boolean(stats.significant?)
    end
  end

  describe "Demand.fit_and_forecast/1, decision/2, coverage/2" do
    @tag :slow
    test "return the forecast-fan and order-decision shapes the demand page consumes" do
      scenario = Demand.scenario()
      forecast = Demand.fit_and_forecast(scenario)
      horizon = Demand.horizon()

      assert length(forecast.fan95.mean) == horizon
      assert length(forecast.fan95.lower) == horizon
      assert length(forecast.fan95.upper) == horizon
      assert length(forecast.band50.lower) == horizon
      assert length(forecast.band50.upper) == horizon
      assert length(forecast.totals) == forecast.n_draws
      assert forecast.n_draws == Demand.num_samples()
      assert finite?(forecast.expected_total)
      assert %{elapsed_ms: elapsed, method_used: _} = forecast.execution
      assert finite?(elapsed)

      decision = Demand.decision(forecast, 95)

      assert %{
               service_level: 95,
               order_units: order_units,
               expected_total: expected,
               safety_stock: safety,
               exceed_draws: exceed,
               n_draws: n_draws,
               naive_safety_stock: naive
             } = decision

      assert is_integer(order_units)
      assert finite?(expected)
      assert finite?(safety)
      assert is_integer(exceed)
      assert n_draws == forecast.n_draws
      assert finite?(naive)

      coverage = Demand.coverage(forecast, scenario.future)
      assert is_integer(coverage)
      assert coverage >= 0 and coverage <= horizon
    end
  end

  describe "Diagnostics.run/1" do
    @tag :slow
    test "returns every key the diagnostics page and its five checks consume" do
      result = Diagnostics.scenario() |> Diagnostics.run()
      n_pre = Diagnostics.n_pre()
      n_post = Diagnostics.n_post()

      assert length(result.counterfactual_mean) == n_post
      assert length(result.counterfactual_lower) == n_post
      assert length(result.counterfactual_upper) == n_post
      assert length(result.baseline_pre) == n_pre
      assert length(result.residuals) == n_pre
      assert length(result.resid_lower) == n_pre
      assert length(result.resid_upper) == n_pre

      assert %{mean: mean, lower: lower, upper: upper} = result.cumulative
      assert finite?(mean)
      assert finite?(lower)
      assert finite?(upper)
      assert is_boolean(result.significant?)

      assert Map.has_key?(result.verdicts, :prediction_error)
      assert Map.has_key?(result.verdicts, :coverage)
      assert Map.has_key?(result.verdicts, :durbin_watson)
      assert Map.has_key?(result.verdicts, :placebo)
      assert Map.has_key?(result.verdicts, :effect_stability)
      assert result.pass_count == Enum.count(result.verdicts, fn {_k, v} -> v == :pass end)

      assert %{elapsed_ms: _, method_used: _} = result.execution_fit
      assert %{elapsed_ms: _, method_used: _} = result.execution_checks
    end
  end

  describe "Hero.prepare/0 and run/3" do
    test "return the shape the hub hero consumes" do
      prepared = Hero.prepare()
      demo = Hero.run(prepared, 12, 4)

      assert length(demo.counterfactual_mean) == length(demo.band_lower)
      assert length(demo.band_lower) == length(demo.band_upper)
      assert Enum.all?(demo.band_lower, &finite?/1)
      assert Enum.all?(demo.band_upper, &finite?/1)
      assert %{mean: mean, lower: lower, upper: upper} = demo.cumulative
      assert finite?(mean) and finite?(lower) and finite?(upper)
      assert %{elapsed_ms: elapsed, method_used: _} = demo.execution
      assert finite?(elapsed)
      assert is_boolean(demo.significant?)
    end

    test "decomposition spans the whole series and recovers the planted weekly rhythm" do
      prepared = Hero.prepare()
      demo = Hero.run(prepared, 40, 16)
      total = length(demo.observations)

      assert length(demo.decomposition.trend) == total
      assert length(demo.decomposition.weekly) == total
      assert length(demo.point_effects.mean) == total - Hero.pre_end()

      # Projected components must add up to the counterfactual mean.
      projected =
        Enum.zip_with(
          Enum.drop(demo.decomposition.trend, Hero.pre_end()),
          Enum.drop(demo.decomposition.weekly, Hero.pre_end()),
          &+/2
        )

      Enum.zip_with(projected, demo.counterfactual_mean, fn a, b ->
        assert_in_delta a, b, 1.0e-6
      end)

      # Learned weekly rhythm over the last pre-campaign week tracks the planted one.
      learned = Enum.slice(demo.decomposition.weekly, 77, 7)
      planted = Enum.slice(demo.scenario.truth.weekly, 77, 7)
      Enum.zip_with(learned, planted, fn a, b -> assert_in_delta a, b, 15.0 end)

      # A cached decomposition for the same noise level is reused, not recomputed.
      again = Hero.run(prepared, 10, 16, decomposition: demo.decomposition)
      assert again.decomposition == demo.decomposition
    end
  end

  describe "Hindsight.prepare/0 and draw/2" do
    test "return the filtered/smoothed/draw shapes the smoother page consumes" do
      prepared = Hindsight.prepare()

      assert length(prepared.filt_means) == length(prepared.observations)
      assert length(prepared.smooth_means) == length(prepared.observations)
      assert finite?(prepared.rmse_filt)
      assert finite?(prepared.rmse_smooth)
      assert %{elapsed_ms: _, method_used: :rts_smoother} = prepared.execution

      draw = Hindsight.draw(prepared, 0)
      assert length(draw.points) == length(prepared.observations)
      assert Enum.all?(draw.points, &finite?/1)
      assert %{elapsed_ms: _, method_used: :carter_kohn_draw} = draw.execution
    end
  end

  describe "KalmanTuner.run/2" do
    test "returns the filter/prediction shape the kalman page consumes" do
      demo = KalmanTuner.run(KalmanTuner.default_q_idx(), KalmanTuner.default_r_idx())

      assert length(demo.pred_means) == length(demo.observations)
      assert length(demo.filt_means) == length(demo.observations)
      assert length(demo.band_lower) == length(demo.observations)
      assert length(demo.band_upper) == length(demo.observations)
      assert finite?(demo.mae_pred)
      assert finite?(demo.mae_filt)
      assert demo.regime in [:trusts_data, :trusts_model, :balanced]
      assert %{elapsed_ms: _, method_used: :kalman_filter} = demo.execution
    end
  end

  describe "Marketing.fast_lane/1 and fit/2" do
    test "fast_lane/1 returns the shape the page consumes on every slider drag" do
      result = Marketing.scenario(25, 10) |> Marketing.fast_lane()

      assert is_list(result.counterfactual_mean)
      assert length(result.band_lower) == length(result.counterfactual_mean)
      assert length(result.band_upper) == length(result.counterfactual_mean)
      assert %{mean: mean} = result.cumulative
      assert finite?(mean)
      assert %{elapsed_ms: elapsed, method_used: _} = result.execution
      assert finite?(elapsed)
      assert is_boolean(result.significant?)
    end

    @tag :slow
    test "fit/2 returns the Bayesian-lane shape the page consumes" do
      result = Marketing.fit(25, 10)

      assert length(result.counterfactual_mean) == length(result.band_lower)
      assert length(result.band_lower) == length(result.band_upper)
      assert length(result.cumulative_draws) == result.num_samples
      assert %{cumulative: cum, cumulative_lower: lo, cumulative_upper: hi} = result.effect
      assert finite?(cum) and finite?(lo) and finite?(hi)
      assert finite?(result.relative_lower)
      assert finite?(result.relative_upper)
      assert is_boolean(result.significant?)
      assert %{elapsed_ms: _, method_used: _} = result.execution
    end
  end

  describe "NoiseQuiz.batch/1" do
    test "returns the four-walk verdict shape the noise page consumes" do
      batch = NoiseQuiz.batch(0)

      assert length(batch.walks) == 4
      assert Enum.all?(batch.walks, &(length(&1) == NoiseQuiz.n()))
      assert length(batch.verdicts) == 4
      assert batch.planted in 0..3

      for v <- batch.verdicts do
        assert finite?(v.mean)
        assert finite?(v.lower)
        assert finite?(v.upper)
        assert is_boolean(v.excludes_zero?)
      end

      assert %{elapsed_ms: _, method_used: :estimate_from_filter} = batch.execution
      # Deterministic seed base 0 is the exact batch the noise page mounts
      # with; it must be a vetted (clean) set, or the page's premise breaks.
      assert batch.clean?
    end

    test "an exhausted (non-clean) batch renders the neutral verdict, not the absolute claim" do
      alias BstsSiteWeb.Engine.NoiseLive

      non_clean = %{clean?: false, labels: NoiseQuiz.labels(), planted: 0}

      assert NoiseLive.verdict_line(0, non_clean) ==
               "This round was too close to call. Try four new lines."

      assert NoiseLive.verdict_line(1, non_clean) ==
               "This round was too close to call. Try four new lines."

      assert NoiseLive.verdict_tone(0, non_clean) == :neutral
    end
  end

  describe "PlaceStudy.fit/3" do
    test "returns the shape the places page consumes, at every number of changed stores" do
      for changed <- PlaceStudy.changed_range() do
        result = PlaceStudy.fit(15, changed, 8)

        assert Enum.map(result.plan, & &1.weeks) == [2, 4, 8]
        assert Enum.all?(result.plan, &(is_nil(&1.reason) and finite?(&1.detectable_rise)))
        assert %{reason: nil, effect: effect, lower: lower, upper: upper} = result.estimate
        assert lower < effect and effect < upper
        assert %{method_used: _, elapsed_ms: _} = result.plan_execution
        assert %{method_used: _, elapsed_ms: _} = result.estimate_execution
      end
    end

    test "the plan does not depend on the planted effect, and the estimate does" do
      rise = PlaceStudy.fit(30, 2, 4)
      fall = PlaceStudy.fit(-30, 2, 4)

      assert rise.plan == fall.plan
      assert rise.estimate.lower > 0
      assert fall.estimate.upper < 0
    end

    test "slider values outside their bounds are clamped" do
      assert %{effect: 30, changed_count: 4, noise: 4} = PlaceStudy.scenario("99", "9", "-1")
    end
  end

  describe "PlaceStudyLive copy" do
    alias BstsSiteWeb.Demos.PlaceStudyLive

    @estimate %{
      effect: 0.1,
      lower: 0.04,
      upper: 0.16,
      detectable_rise: 0.09,
      detectable_fall: 0.08
    }

    test "says how large the effect was, or that it can't tell" do
      assert PlaceStudyLive.summary_line(@estimate) ==
               "Sales rose by about 10.0%, and likely by between 4.0% and 16.0%."

      assert PlaceStudyLive.summary_line(%{effect: -0.1, lower: -0.16, upper: -0.04}) ==
               "Sales fell by about 10.0%, and likely by between 4.0% and 16.0%."

      assert PlaceStudyLive.summary_line(%{effect: 0.02, lower: -0.04, upper: 0.08}) =~
               "Can't tell. Sales may have risen or fallen"
    end

    test "grades the range and flags effects too small to detect" do
      refute PlaceStudyLive.grade_line(@estimate, %{effect: 10}) =~
               "smaller than this data can usually show"

      assert PlaceStudyLive.grade_line(@estimate, %{effect: 5}) =~
               "smaller than this data can usually show"

      assert PlaceStudyLive.grade_line(@estimate, %{effect: 30}) =~ "outside its likely range"

      refute PlaceStudyLive.grade_line(@estimate, %{effect: 0}) =~
               "smaller than this data can usually show"
    end
  end

  describe "Policy.fit/2" do
    @tag :slow
    test "returns the shape the policy page consumes" do
      result = Policy.fit(-18, 8)

      assert length(result.counterfactual_mean) == length(result.band_lower)
      assert length(result.band_lower) == length(result.band_upper)
      assert length(result.cumulative_draws) == result.num_samples

      assert %{
               cumulative: cum,
               cumulative_lower: lo,
               cumulative_upper: hi,
               per_period: per,
               relative: rel
             } = result.effect

      assert finite?(cum) and finite?(lo) and finite?(hi) and finite?(per) and finite?(rel)
      assert is_boolean(result.significant?)
      assert is_integer(result.n_post)
      assert %{elapsed_ms: _, method_used: _} = result.execution
    end
  end

  describe "Speed.prepare/0 and race/0" do
    test "prepare/0 returns the shape the speed page mounts with" do
      demo = Speed.prepare()

      assert length(demo.counterfactual_mean) == length(demo.band_lower)
      assert length(demo.band_lower) == length(demo.band_upper)
      assert %{mean: mean} = demo.cumulative
      assert finite?(mean)
      assert %{elapsed_ms: elapsed, method_used: _} = demo.execution
      assert finite?(elapsed)
    end

    test "the sample count follows the engine, and the shown code matches it" do
      assert Speed.mcmc_samples() == 30
      assert Speed.code_snippet() =~ "num_samples: 30,"

      previous = Nx.Defn.default_options(compiler: Nx.Defn.Evaluator)

      try do
        assert Speed.mcmc_samples() == 2000
        assert Speed.code_snippet() =~ "num_samples: 2000,"
        assert Speed.code_snippet() =~ "burn_in: 1000,"
      after
        Nx.Defn.default_options(previous)
      end
    end

    test "how_much_longer/1 never claims a slowdown the clock did not show" do
      assert Speed.how_much_longer(41.6) == "42 times"
      assert Speed.how_much_longer(2.34) == "2.3 times"
      assert Speed.how_much_longer(1.1) == "about the same"
      assert Speed.how_much_longer(0.6) == "not longer this time"
    end

    @tag :slow
    test "race/0 returns three comparable, gradeable lanes" do
      race = Speed.race()

      assert length(race.lanes) == 3

      for lane <- race.lanes do
        assert %{id: _, label: _, ms: ms, cumulative: %{mean: mean}, method: _} = lane
        assert finite?(ms)
        assert finite?(mean)
      end

      assert finite?(race.mean_spread)
      assert finite?(race.speedup)
      assert %{elapsed_ms: _, method_used: _} = race.operational_execution
    end
  end

  describe "Tv.prepare/0 and run/5" do
    test "return the per-spot attribution shape the tv page consumes" do
      prepared = Tv.prepare()
      d = Tv.defaults()
      demo = Tv.run(prepared, d.start_a, d.start_b, d.start_c, d.strength)

      assert length(demo.spots) == 3
      assert length(demo.counterfactual_mean) == length(demo.band_lower)
      assert length(demo.band_lower) == length(demo.band_upper)
      assert length(demo.truth_path) == length(demo.observations) - Tv.pre_end()

      for spot <- demo.spots do
        assert finite?(spot.lift)
        assert finite?(spot.lift_sd)
        assert finite?(spot.lift_lower)
        assert finite?(spot.lift_upper)
        assert finite?(spot.p_positive)
        assert is_boolean(spot.earned?)
      end

      assert finite?(demo.attributed_sum)
      assert finite?(demo.attributed_total_sd)
      assert finite?(demo.union_lift)
      assert is_list(demo.overlap_groups)
      assert %{elapsed_ms: _, method_used: _} = demo.execution
    end
  end
end
