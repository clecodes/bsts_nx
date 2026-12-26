defmodule BstsNx.ExperimentPlanner do
  @moduledoc """
  Plans an intervention before it runs.

  Answers these questions about an analysis that compares post-period outcomes
  with a forecast from the pre-period, as `BstsNx.Operational` does:

    * `plan/3` — how long must the intervention run to detect a given effect?
    * `peeking/3` — how often does checking the result repeatedly raise a false
      alarm, and what threshold would prevent that?
    * `monitor/4` — once it is running, has it crossed that threshold yet?

  The first two simulate series with no effect, analyse each one, and count how often the
  interval for the cumulative effect excludes zero. The analysis reads only the
  pre-period, so an additive effect shifts the estimate by exactly its own size
  and the same simulations serve every effect size.

  ## Typical use

      spec = BstsNx.Components.local_level_spec(initial_state: hd(history), initial_cov: 100.0)
      spec = BstsNx.ExperimentPlanner.calibrate(history, spec, seed: 1)

      plan = BstsNx.ExperimentPlanner.plan(history, spec, lift: 0.05, durations: [7, 14, 28])
      plan.recommendation

      peeking = BstsNx.ExperimentPlanner.peeking(spec, length(history), looks: 1..28)
      peeking.any_look_rate

      # Each day, with every outcome since the intervention began:
      BstsNx.ExperimentPlanner.monitor(history, outcomes, spec, peeking).status

  ## What the numbers assume

  By default the simulated world is the model itself, with variances known
  exactly, which is the best case. Two options relax that:

    * `:refit` — re-estimate the variances on every simulated pre-period, as a
      real analysis would. Costs one MCMC run per simulation.
    * `:truth` — simulate from a different `BstsNx.ModelSpec` than the one that
      analyses the data, to see what a wrong model does.

  To compare sets of controls, calibrate and plan with one spec per set. A spec
  with regressors must have rows for the history and for the longest duration, so
  the plan is conditional on the future control values you supply.

  ## Unusual days

  Real series have days the model does not expect: holidays, storms, outages.
  When a result is checked daily, one such day early on can look like an effect.
  `peeking/3` and `monitor/4` guard against this in two ways:

    * `:day_limit` — in the score that raises the alarm, no single day counts for
      more than this many standard deviations (default: 2.0). A lasting effect
      still builds up, but a very large one takes a few days to raise the alarm
      rather than one. `peeking/3` returns the first look that can, as
      `:earliest_alarm`.
    * `:ignore` — known unusual days, such as holidays, left out of the analysis
      altogether. Name them before the intervention starts.
      Leaving them out of the history makes the fitted model more confident, which
      raises detection but can raise false alarms too.

  These guards help but are not a guarantee. On public daily series where nothing
  was changed, monitoring aimed at 5% raised false alarms in 6% to 10% of cases
  with the day limit, and in 11% to 13% without it. See the
  [placebo audit](https://github.com/clecodes/bsts_nx/tree/main/bench/placebo_audit) in the source repository.

  Longer is not always better. When the level drifts, forecast uncertainty can
  grow faster than the accumulated effect, and detection falls with duration.
  """

  alias BstsNx.{Forward, GibbsSampler, KalmanFilter, ModelSpec, ObservationSchedule}
  alias BstsNx.{Operational, Utils, Validation}

  @type look :: %{
          look: pos_integer(),
          single_look_rate: float(),
          any_look_rate: float()
        }

  @type plan_row :: %{
          duration: pos_integer(),
          effect: float(),
          sd: float(),
          detection_rate: float(),
          detection_rate_se: float(),
          theoretical_power: float(),
          false_alarm_rate: float(),
          minimum_detectable: %{effect: float(), lift: float() | nil},
          history_check: %{
            windows: non_neg_integer(),
            false_alarms: non_neg_integer(),
            z_rms: float() | nil
          }
        }

  @doc """
  Returns `spec` with its variances replaced by posterior medians fitted to `history`.

  ## Options

    * `:num_samples` — posterior samples (default: 200)
    * `:burn_in` — discarded iterations (default: half of `:num_samples`)
    * `:ignore` — positions in `history`, counted from 1, to treat as missing.
      Their values may be `nil`.
    * `:seed` or `:key` — PRNG control (default seed: 42)
  """
  @spec calibrate([number()] | Nx.t(), ModelSpec.t(), keyword()) :: ModelSpec.t()
  def calibrate(history, %ModelSpec{} = spec, opts \\ []) do
    validate_options!(opts, [:num_samples, :burn_in, :seed, :key, :ignore])
    spec = validate_spec!(spec)
    ignore = ignore!(opts)
    history = history_list!(history, "history", ignore)
    if ignored?(ignore, 1..length(history)), do: raise(ArgumentError, "every period is ignored")
    num_samples = Keyword.get(opts, :num_samples, 200)
    Utils.validate_positive_integer!("num_samples", num_samples)

    observations =
      history
      |> Enum.with_index(1)
      |> Enum.map(fn {value, period} -> if period not in ignore, do: value end)

    samples =
      without_gap_warnings(ignore, fn ->
        GibbsSampler.sample_structured(
          observations,
          trim_schedule(spec, length(history)),
          num_samples,
          burn_in: Keyword.get(opts, :burn_in, div(num_samples, 2)),
          key: key(opts),
          retain: :terminal
        )
      end)

    q_diagonals = Enum.map(samples, &(&1.q_matrix |> Nx.take_diagonal() |> Nx.to_flat_list()))

    q_specs =
      Enum.map(spec.q_specs, fn q_spec ->
        %{q_spec | initial: q_diagonals |> Enum.map(&Enum.at(&1, q_spec.dim_index)) |> median()}
      end)

    obs_var = samples |> Enum.map(&(&1.obs_var |> Nx.squeeze() |> Nx.to_number())) |> median()
    %{spec | q_specs: q_specs, obs_var: obs_var}
  end

  @doc """
  Estimates how often an effect would be detected at each candidate duration.

  `history` is the pre-period the real analysis would use. The intervention is
  assumed to start immediately after it.

  ## Options

  Give exactly one effect size:

    * `:lift` — fraction of the forecast baseline, such as `0.05`
    * `:effect` — constant change per period, in the units of the series

  And optionally:

    * `:durations` — candidate lengths in periods (default: `[7, 14, 28]`)
    * `:alpha` — two-sided error rate for the interval (default: 0.05)
    * `:power` — required detection rate, above 0.5 (default: 0.8)
    * `:sims` — simulated series (default: 1000)
    * `:refit` — `true` or `calibrate/3` options, to re-estimate variances in
      every simulation (default: `false`)
    * `:truth` — `BstsNx.ModelSpec` to simulate from (default: `spec`)
    * `:seed` or `:key` — PRNG control (default seed: 42)

  ## Returns

  A map with `:recommendation` and one row per duration in `:rows`.

  The recommendation is one of:

    * `{:run, duration}` — the shortest duration that reaches `:power`
    * `:underpowered` — no duration does
    * `:false_alarms_too_high` — some durations do, but only where the false
      alarm rate is above `:alpha` by more than two standard errors

  In each row, `:detection_rate` counts intervals that exclude zero on the
  correct side. `:theoretical_power` and `:minimum_detectable` assume the
  variances and model are exactly right. `:minimum_detectable` is per period.

  `:history_check` runs the analysis at past dates when nothing is supposed to
  have happened, using non-overlapping windows in the second half of `history`.
  `:z_rms` should be near 1. A clearly larger value means the model understates
  uncertainty on your real data and the plan is too optimistic. There are often
  few windows, and the variances may have been fitted to the same data, so this
  can expose a bad model but cannot prove a good one.
  """
  @spec plan([number()] | Nx.t(), ModelSpec.t(), keyword()) :: %{
          recommendation: {:run, pos_integer()} | :underpowered | :false_alarms_too_high,
          rows: [plan_row()],
          alpha: float(),
          power: float(),
          sims: pos_integer()
        }
  def plan(history, %ModelSpec{} = spec, opts \\ []) do
    validate_options!(opts, [:lift, :effect, :durations, :power | simulation_options()])
    history = history_list!(history)
    durations = periods!(Keyword.get(opts, :durations, [7, 14, 28]), :durations)
    power = power!(Keyword.get(opts, :power, 0.8))
    alpha = alpha!(opts)
    z = Utils.z_score(alpha)
    pre_count = length(history)
    horizon = List.last(durations)

    prepared = prepare(validate_spec!(spec), pre_count, horizon)
    {baseline, %{cumulative: sds}} = forecast(prepared, history)
    baseline_sums = running_sum(baseline)
    effects = cumulative_effects!(opts, baseline_sums, durations, horizon)
    paths = simulate(spec, pre_count, horizon, opts)

    totals =
      Enum.map(paths, fn {errors, sds} -> errors |> running_sum() |> Enum.zip(sds.cumulative) end)

    rows =
      Enum.map(durations, fn duration ->
        i = duration - 1
        sd = Enum.at(sds, i)
        effect = Enum.at(effects, i)
        direction = if effect < 0, do: -1.0, else: 1.0
        at_duration = Enum.map(totals, &Enum.at(&1, i))

        detection_rate =
          rate(at_duration, fn {error, sim_sd} -> direction * (error + effect) / sim_sd > z end)

        minimum = (z + Utils.z_score(2.0 * (1.0 - power))) * sd
        baseline_sum = Enum.at(baseline_sums, i)

        %{
          duration: duration,
          effect: effect,
          sd: sd,
          detection_rate: detection_rate,
          detection_rate_se: standard_error(detection_rate, length(paths)),
          theoretical_power: normal_cdf(abs(effect) / sd - z),
          false_alarm_rate: rate(at_duration, &false_alarm?(&1, z)),
          minimum_detectable: %{
            effect: minimum / duration,
            lift: if(baseline_sum > 0, do: minimum / baseline_sum)
          },
          history_check: history_check(history, spec, duration, z)
        }
      end)

    %{
      recommendation: recommend(rows, power, alpha, length(paths)),
      rows: rows,
      alpha: alpha,
      power: power,
      sims: length(paths)
    }
  end

  @doc """
  Measures the false alarm rate of checking a running intervention repeatedly.

  Simulates series with no effect and a pre-period of `pre_count` observations.
  At each look the analysis covers everything since the intervention began, and
  the watcher stops at the first interval that excludes zero.

  ## Options

    * `:looks` — periods after which the result is checked, as a list or range
      (default: `1..28`, a daily check for four weeks)
    * `:effect` — constant change per period; also reports how often and how soon
      monitoring at `:adjusted_z` would detect it
    * `:day_limit` — the most standard deviations a single day may count for in
      the alarm score, or `nil` for no limit. The default is 2.0, or no limit
      in designs where no effect, however large, could then raise the alarm.
    * `:ignore` — periods to leave out, counted from the start of the history, so
      that `pre_count + 1` is the first day of the intervention
    * `:alpha`, `:sims`, `:refit`, `:truth`, `:seed`, `:key` — as in `plan/3`

  ## Returns

  The first four describe an ordinary analysis without the day limit, to show
  what repeated checking costs.

    * `:looks` — for each look, `:single_look_rate` (checking only then) and
      `:any_look_rate` (checking then and at every earlier look)
    * `:final_look_rate` — false alarm rate when only the last look counts
    * `:any_look_rate` — false alarm rate when any look can stop the experiment
    * `:any_look_rate_se` — its simulation standard error
    * `:z` — the usual threshold for one look
    * `:adjusted_z` — the alarm threshold for the score `monitor/4` computes. It
      would hold the false alarm rate at `:alpha` across all of these looks. It
      is specific to this model, pre-period length, look schedule, day limit and
      ignored periods, and is itself a simulation estimate.
    * `:interval_z` — the same without the day limit; `monitor/4` uses it for the
      bounds it reports. Equal to `:adjusted_z` when there is no limit.
    * `:earliest_alarm` — the first look at which a very large effect that starts
      on the first day would raise the alarm
    * `:pre_count`, `:day_limit`, `:ignore` — as used; `monitor/4` applies them
    * `:monitored` — `nil` without `:effect`. Otherwise `:detection_rate`, the
      share of experiments that stop in the correct direction at `:adjusted_z`;
      `:mean_look`, the average period at which they end, counting those that
      run to the last look; and `:final_look_detection_rate`, for comparison,
      from a single check at the last look with the usual threshold.
  """
  @spec peeking(ModelSpec.t(), pos_integer(), keyword()) :: %{
          looks: [look()],
          final_look_rate: float(),
          any_look_rate: float(),
          any_look_rate_se: float(),
          z: float(),
          adjusted_z: float(),
          interval_z: float(),
          earliest_alarm: pos_integer(),
          alpha: float(),
          sims: pos_integer(),
          pre_count: pos_integer(),
          day_limit: number() | nil,
          ignore: [pos_integer()],
          monitored:
            nil
            | %{
                detection_rate: float(),
                mean_look: float(),
                final_look_detection_rate: float()
              }
        }
  def peeking(%ModelSpec{} = spec, pre_count, opts \\ []) do
    validate_options!(opts, [:looks, :effect, :day_limit, :ignore | simulation_options()])
    Utils.validate_positive_integer!("pre_count", pre_count)
    looks = periods!(Keyword.get(opts, :looks, 1..28), :looks)
    alpha = alpha!(opts)
    z = Utils.z_score(alpha)
    effect = opts |> Keyword.get(:effect) |> peeking_effect!()
    requested_limit = opts |> Keyword.get(:day_limit, 2.0) |> day_limit!()
    ignore = ignore!(opts)
    horizon = List.last(looks)

    if ignored?(ignore, 1..pre_count) or ignored?(ignore, (pre_count + 1)..(pre_count + horizon)) do
      raise ArgumentError, "every period before or after the intervention is ignored"
    end

    paths = simulate(spec, pre_count, horizon, opts)
    abs_scores = fn limit -> Enum.map(paths, &(&1 |> scores(limit, looks) |> magnitudes())) end
    maxima = fn scores -> Enum.map(scores, &Enum.max/1) end

    abs_z = abs_scores.(nil)
    running_max = Enum.map(abs_z, &Enum.scan(&1, fn value, highest -> max(value, highest) end))
    interval_z = abs_z |> maxima.() |> upper_quantile(alpha)

    limited_z =
      if requested_limit,
        do: requested_limit |> abs_scores.() |> maxima.() |> upper_quantile(alpha)

    limited_alarm =
      if requested_limit, do: earliest_alarm(paths, looks, requested_limit, limited_z)

    if requested_limit && is_nil(limited_alarm) && Keyword.has_key?(opts, :day_limit) do
      raise ArgumentError,
            "with day_limit #{requested_limit}, no effect could raise the alarm in this " <>
              "design; use a larger limit or nil"
    end

    {limit, adjusted_z, earliest_alarm} =
      if limited_alarm,
        do: {requested_limit, limited_z, limited_alarm},
        else: {nil, interval_z, counted_look(looks, pre_count, ignore)}

    rows =
      [looks, exceedance_rates(abs_z, z), exceedance_rates(running_max, z)]
      |> Enum.zip_with(fn [look, single, any] ->
        %{look: look, single_look_rate: single, any_look_rate: any}
      end)

    last = List.last(rows)
    sims = length(abs_z)

    %{
      looks: rows,
      final_look_rate: last.single_look_rate,
      any_look_rate: last.any_look_rate,
      any_look_rate_se: standard_error(last.any_look_rate, sims),
      z: z,
      adjusted_z: adjusted_z,
      interval_z: interval_z,
      earliest_alarm: earliest_alarm,
      alpha: alpha,
      sims: sims,
      pre_count: pre_count,
      day_limit: limit,
      ignore: ignore,
      monitored: if(effect, do: monitored(paths, looks, effect, z, adjusted_z, limit))
    }
  end

  @doc """
  Checks a running intervention against the threshold from `peeking/3`.

  `history` is the pre-period, `outcomes` every observation since the
  intervention began, and `peeking` the result of `peeking/3` for the same spec
  and history length. Fix all three inputs to the design before the intervention
  starts: choosing the model or the looks after seeing outcomes brings back the
  false alarms this is meant to prevent.

  Only scheduled looks are evaluated, up to the first one that crosses the
  threshold. Outcomes after the last completed look are not used until the next.
  Values on ignored periods are not used and may be `nil`.

  ## Returns

    * `:status` — `:effect_detected`, `:continue` (looks remain) or
      `:no_effect_detected` (the schedule is finished; this is not evidence that
      the effect is zero)
    * `:looks` — for each evaluated look, the `:score` that is compared with the
      threshold, the cumulative `:effect` over the days that count with its `:sd`,
      and `:lower` and `:upper` bounds valid across all looks. The effect and its
      bounds have no day limit, so after an unusual day they can exclude zero
      while the status is still `:continue`.
    * `:next_look` — the next scheduled look, or `nil` when the experiment is over

  An effect that stops an experiment early tends to be overestimated, because
  stopping favours looks where the noise happened to help.
  """
  @spec monitor([number()] | Nx.t(), [number()] | Nx.t(), ModelSpec.t(), map()) :: %{
          status: :effect_detected | :continue | :no_effect_detected,
          looks: [
            %{
              look: pos_integer(),
              score: float(),
              effect: float(),
              sd: float(),
              lower: float(),
              upper: float()
            }
          ],
          next_look: pos_integer() | nil
        }
  def monitor(history, outcomes, %ModelSpec{} = spec, %{looks: schedule} = peeking) do
    %{pre_count: pre_count, ignore: ignore} = peeking
    history = history_list!(history, "history", ignore)

    outcomes =
      if outcomes == [],
        do: [],
        else: history_list!(outcomes, "outcomes", Enum.map(ignore, &(&1 - pre_count)))

    if length(history) != pre_count do
      raise ArgumentError,
            "peeking was simulated for #{pre_count} pre-period observations, " <>
              "but history has #{length(history)}"
    end

    {due, remaining} =
      schedule |> Enum.map(& &1.look) |> Enum.split_while(&(&1 <= length(outcomes)))

    looks = evaluate_looks(history, outcomes, validate_spec!(spec), due, peeking)
    detected? = Enum.any?(looks, &crossed?(&1, peeking))

    status =
      cond do
        detected? -> :effect_detected
        remaining == [] -> :no_effect_detected
        true -> :continue
      end

    %{
      status: status,
      looks: looks,
      next_look: if(detected?, do: nil, else: List.first(remaining))
    }
  end

  # The cumulative effect over the whole of `outcomes`, its standard deviation and
  # the number of periods counted: what `monitor/4` computes for one look, without
  # the schedule and threshold. `BstsNx.EffectVerdict` uses it. `history` and
  # `outcomes` must be numbers everywhere, also at ignored positions, which are
  # counted from the start of the history.
  @doc false
  def forecast_effect(history, outcomes, %ModelSpec{} = spec, ignore) do
    {baseline, sds} =
      spec |> prepare(length(history), length(outcomes), ignore) |> forecast(history)

    %{
      effect: outcomes |> errors(baseline, sds) |> Enum.sum(),
      sd: List.last(sds.cumulative),
      counted: Enum.count(sds.daily, &(&1 > 0.0))
    }
  end

  defp evaluate_looks(_history, _outcomes, _spec, [], _peeking), do: []

  defp evaluate_looks(history, outcomes, spec, due, peeking) do
    {baseline, sds} =
      spec |> prepare(length(history), List.last(due), peeking.ignore) |> forecast(history)

    errors = errors(outcomes, baseline, sds)
    scores = scores({errors, sds}, peeking.day_limit, due)
    totals = errors |> running_sum() |> Enum.zip(sds.cumulative) |> List.to_tuple()

    looks =
      Enum.zip_with(due, scores, fn look, score ->
        {effect, sd} = elem(totals, look - 1)
        margin = peeking.interval_z * sd

        %{
          look: look,
          score: score,
          effect: effect,
          sd: sd,
          lower: effect - margin,
          upper: effect + margin
        }
      end)

    {before, from_crossing} = Enum.split_while(looks, &(not crossed?(&1, peeking)))
    before ++ Enum.take(from_crossing, 1)
  end

  defp crossed?(look, peeking), do: abs(look.score) > peeking.adjusted_z

  defp monitored(paths, looks, effect, z, adjusted_z, limit) do
    direction = if effect < 0, do: -1.0, else: 1.0

    # Signed so that a positive score favours the true direction.
    shifted =
      Enum.map(paths, fn {errors, sds} ->
        errors =
          Enum.zip_with(errors, sds.daily, fn error, sd ->
            if sd > 0.0, do: direction * (error + effect), else: 0.0
          end)

        {errors, sds}
      end)

    ends =
      Enum.map(shifted, fn path ->
        path
        |> scores(limit, looks)
        |> Enum.zip(looks)
        |> Enum.find({0.0, List.last(looks)}, fn {score, _look} -> abs(score) > adjusted_z end)
      end)

    final = Enum.map(shifted, &(&1 |> scores(nil, [List.last(looks)]) |> hd()))

    %{
      detection_rate: rate(ends, fn {score, _look} -> score > 0 end),
      mean_look: Enum.sum_by(ends, &elem(&1, 1)) / length(ends),
      final_look_detection_rate: rate(final, &(&1 > z))
    }
  end

  # ---------------------------------------------------------------------------
  # Simulation
  # ---------------------------------------------------------------------------

  # One path per simulated series: the estimated effect in every post-period step
  # up to `horizon` (pure error, as nothing was planted), and the standard
  # deviations the analysis reports for each step and for each running total.
  defp simulate(spec, pre_count, horizon, opts) do
    spec = validate_spec!(spec)
    truth = opts |> Keyword.get(:truth, spec) |> validate_spec!()
    sims = Keyword.get(opts, :sims, 1000)
    Utils.validate_positive_integer!("sims", sims)
    refit = refit_options!(Keyword.get(opts, :refit, false))

    ignore = ignore!(opts)
    prepared = prepare(spec, pre_count, horizon, ignore)
    world = world(prepare(truth, pre_count, horizon))
    known_sds = if refit, do: nil, else: known_sds(prepared)

    opts
    |> key()
    |> seeds(sims)
    |> Task.async_stream(
      fn seed ->
        {pre, post} = seed |> simulate_series(world) |> Enum.split(pre_count)

        {baseline, sds} =
          if refit do
            fitted = calibrate(pre, spec, [seed: elem(seed, 0), ignore: ignore] ++ refit)
            forecast(prepare(fitted, pre_count, horizon, ignore), pre)
          else
            {baseline_mean(prepared, pre), known_sds}
          end

        {errors(post, baseline, sds), sds}
      end,
      timeout: :infinity
    )
    |> Enum.map(fn {:ok, path} -> path end)
  end

  # Ignored steps have no standard deviation and contribute nothing.
  defp errors(actual, baseline, sds) do
    Enum.zip_with([actual, baseline, sds.daily], fn [value, expected, sd] ->
      if sd > 0.0, do: value - expected, else: 0.0
    end)
  end

  # Running total of the errors in standard deviations at each look. With a
  # limit, each step first counts for at most that many of its own.
  defp scores({errors, sds}, limit, looks) do
    errors =
      if limit,
        do: Enum.zip_with(errors, sds.daily, &(&1 |> max(-limit * &2) |> min(limit * &2))),
        else: errors

    scores =
      errors
      |> running_sum()
      |> Enum.zip_with(sds.cumulative, fn total, sd -> if sd > 0.0, do: total / sd, else: 0.0 end)
      |> List.to_tuple()

    Enum.map(looks, &elem(scores, &1 - 1))
  end

  # The first look at which every simulated analysis would alarm if every step
  # counted for as much as the limit allows.
  defp earliest_alarm(paths, looks, limit, adjusted_z) do
    paths
    |> Enum.uniq_by(fn {_errors, sds} -> sds end)
    |> Enum.map(fn {_errors, sds} ->
      scores({Enum.map(sds.daily, &(&1 * limit)), sds}, nil, looks)
    end)
    |> Enum.zip_with(&Enum.min/1)
    |> Enum.zip(looks)
    |> Enum.find_value(fn {score, look} -> if score > adjusted_z, do: look end)
  end

  # Without a limit, any look with at least one counted step can alarm.
  defp counted_look(looks, pre_count, ignore) do
    Enum.find(looks, fn look -> not ignored?(ignore, (pre_count + 1)..(pre_count + look)) end)
  end

  defp magnitudes(values), do: Enum.map(values, &abs/1)

  defp prepare(spec, pre_count, horizon, ignore \\ []) do
    prepared =
      Operational.prepare(spec, {1, pre_count}, {pre_count + 1, pre_count + horizon})

    if ignore == [] do
      prepared
    else
      # An all-zero observation row leaves the state estimate as it was.
      blank = fn rows, periods ->
        counts = Enum.map(periods, &[if(&1 in ignore, do: 0.0, else: 1.0)])
        Nx.multiply(rows, Nx.tensor(counts, type: Nx.type(rows)))
      end

      post = (pre_count + 1)..(pre_count + horizon)

      %{
        prepared
        | pre_h: blank.(prepared.pre_h, 1..pre_count),
          post_h: blank.(prepared.post_h, post)
      }
      |> Map.put(:counts, Enum.map(post, &(&1 not in ignore)))
    end
  end

  # Plain floats: a simulated series is a few hundred tiny matrix-vector
  # products, which cost far more as individual tensor operations.
  defp world(prepared) do
    %{
      f: Nx.to_list(prepared.f),
      h: Nx.to_list(prepared.pre_h) ++ Nx.to_list(prepared.post_h),
      q_sds: prepared.q |> Nx.take_diagonal() |> Nx.to_flat_list() |> Enum.map(&:math.sqrt/1),
      obs_sd: prepared.r |> Nx.to_number() |> :math.sqrt(),
      x0: Nx.to_flat_list(prepared.x0),
      p0_chol: prepared.p0 |> Utils.safe_cholesky() |> Nx.to_list()
    }
  end

  defp simulate_series(seed, world) do
    {noise, rand} = normals(length(world.x0), :rand.seed_s(:exsss, seed))
    x0 = add(world.x0, mat_vec(world.p0_chol, noise))

    {series, _} =
      Enum.map_reduce(world.h, {x0, rand}, fn h, {x, rand} ->
        {noise, rand} = normals(length(x), rand)
        {obs_noise, rand} = :rand.normal_s(rand)
        x = world.f |> mat_vec(x) |> add(Enum.zip_with(noise, world.q_sds, &(&1 * &2)))
        {dot(h, x) + world.obs_sd * obs_noise, {x, rand}}
      end)

    series
  end

  defp normals(count, rand), do: Enum.map_reduce(1..count, rand, fn _, r -> :rand.normal_s(r) end)

  defp seeds(key, count) do
    rand = :rand.seed_s(:exsss, key |> Nx.to_flat_list() |> Utils.derive_exsss_seed())

    {seeds, _} =
      Enum.map_reduce(1..count, rand, fn _, rand ->
        {a, rand} = :rand.uniform_s(4_294_967_295, rand)
        {b, rand} = :rand.uniform_s(4_294_967_295, rand)
        {c, rand} = :rand.uniform_s(4_294_967_295, rand)
        {{a, b, c}, rand}
      end)

    seeds
  end

  # ---------------------------------------------------------------------------
  # Analysis: the forecast baseline of `Operational`, for every prefix at once
  # ---------------------------------------------------------------------------

  defp forecast(prepared, pre) do
    {x, p} = final_state(prepared, pre)

    {means, variances, cumulative} =
      Forward.forecast_moment_paths_defn(x, p, prepared.f, prepared.q, prepared.post_h, 0)

    {Nx.to_flat_list(means), standard_deviations(variances, cumulative, prepared)}
  end

  # The covariance recursion never looks at the data, so with fixed variances
  # one pass serves every simulated series.
  defp known_sds(prepared) do
    {_baseline, sds} = forecast(prepared, List.duplicate(0.0, prepared.pre_count))
    sds
  end

  defp baseline_mean(prepared, pre) do
    {x, _p} = final_state(prepared, pre)
    f = Nx.to_list(prepared.f)

    {means, _x} =
      prepared.post_h
      |> Nx.to_list()
      |> Enum.map_reduce(Nx.to_flat_list(x), fn h, x ->
        x = mat_vec(f, x)
        {dot(h, x), x}
      end)

    means
  end

  defp final_state(prepared, pre) do
    {xs, ps} =
      KalmanFilter.filter_defn_multi(
        Nx.tensor(pre, type: {:f, 64}),
        prepared.f,
        prepared.pre_h,
        prepared.q,
        prepared.r,
        prepared.x0,
        prepared.p0
      )

    {xs[-1], ps[-1]}
  end

  # `forecast_moment_paths_defn/6` leaves out the observation noise. Steps that do
  # not count get a daily standard deviation of zero.
  defp standard_deviations(variances, cumulative, prepared) do
    obs_var = Nx.to_number(prepared.r)
    variances = Nx.to_flat_list(variances)
    counts = Map.get(prepared, :counts) || Enum.map(variances, fn _ -> true end)

    daily =
      Enum.zip_with(variances, counts, fn variance, counts? ->
        if counts?, do: :math.sqrt(variance + obs_var), else: 0.0
      end)

    totals =
      counts
      |> Enum.scan(0, fn counts?, count -> if counts?, do: count + 1, else: count end)
      |> Enum.zip_with(Nx.to_flat_list(cumulative), &:math.sqrt(&2 + &1 * obs_var))

    %{daily: daily, cumulative: totals}
  end

  defp history_check(history, spec, duration, z) do
    count = length(history)
    earliest = div(count + 1, 2)

    z_scores =
      (count - duration)
      |> Stream.iterate(&(&1 - duration))
      |> Enum.take_while(&(&1 >= earliest))
      |> Enum.map(fn start ->
        cumulative =
          spec
          |> prepare(start, duration)
          |> Operational.forecast(Enum.take(history, start + duration))
          |> get_in([:summary, :cumulative_effect])

        cumulative.mean / cumulative.sd
      end)

    windows = length(z_scores)

    %{
      windows: windows,
      false_alarms: Enum.count(z_scores, &(abs(&1) > z)),
      z_rms: if(windows > 0, do: :math.sqrt(Enum.sum_by(z_scores, &(&1 * &1)) / windows))
    }
  end

  # ---------------------------------------------------------------------------
  # Summaries
  # ---------------------------------------------------------------------------

  defp recommend(rows, power, alpha, sims) do
    allowed = alpha + 2.0 * standard_error(alpha, sims)
    powered = Enum.filter(rows, &(&1.detection_rate >= power))

    case {powered, Enum.find(powered, &(&1.false_alarm_rate <= allowed))} do
      {[], _} -> :underpowered
      {_, nil} -> :false_alarms_too_high
      {_, row} -> {:run, row.duration}
    end
  end

  defp false_alarm?({error, sd}, z), do: abs(error) / sd > z

  defp exceedance_rates(paths, z) do
    Enum.zip_with(paths, fn values -> rate(values, &(&1 > z)) end)
  end

  defp rate(values, fun), do: Enum.count(values, fun) / length(values)

  defp standard_error(rate, count), do: :math.sqrt(rate * (1.0 - rate) / count)

  # The smallest simulated value exceeded by at most `alpha` of the simulations.
  defp upper_quantile(values, alpha) do
    allowed = floor(alpha * length(values))
    values |> Enum.sort(:desc) |> Enum.at(allowed)
  end

  defp normal_cdf(x), do: 0.5 * :math.erfc(-x / :math.sqrt(2.0))

  defp median(values) do
    sorted = Enum.sort(values)
    count = length(sorted)
    middle = div(count, 2)

    if rem(count, 2) == 1,
      do: Enum.at(sorted, middle),
      else: (Enum.at(sorted, middle - 1) + Enum.at(sorted, middle)) / 2.0
  end

  defp running_sum(values), do: Enum.scan(values, &(&1 + &2))
  defp add(a, b), do: Enum.zip_with(a, b, &(&1 + &2))
  defp dot(a, b), do: Enum.zip_reduce(a, b, 0.0, fn x, y, acc -> acc + x * y end)
  defp mat_vec(rows, x), do: Enum.map(rows, &dot(&1, x))

  # ---------------------------------------------------------------------------
  # Options
  # ---------------------------------------------------------------------------

  defp simulation_options, do: [:alpha, :sims, :refit, :truth, :seed, :key]

  defp key(opts), do: Keyword.get_lazy(opts, :key, fn -> Nx.Random.key(opts[:seed] || 42) end)

  defp alpha!(opts) do
    alpha = Keyword.get(opts, :alpha, 0.05)
    Validation.validate_alpha!(alpha)
    alpha
  end

  defp cumulative_effects!(opts, baseline_sums, durations, horizon) do
    case {opts[:lift], opts[:effect]} do
      {lift, nil} when is_number(lift) and lift != 0 ->
        if Enum.any?(durations, &(Enum.at(baseline_sums, &1 - 1) <= 0)) do
          raise ArgumentError, ":lift needs a positive forecast baseline; use :effect instead"
        end

        Enum.map(baseline_sums, &(&1 * lift))

      {nil, effect} when is_number(effect) and effect != 0 ->
        Enum.map(1..horizon, &(&1 * effect * 1.0))

      _ ->
        raise ArgumentError, "give exactly one of :lift or :effect, as a nonzero number"
    end
  end

  defp peeking_effect!(nil), do: nil
  defp peeking_effect!(effect) when is_number(effect) and effect != 0, do: effect

  defp peeking_effect!(effect) do
    raise ArgumentError, "effect must be a nonzero number, got: #{inspect(effect)}"
  end

  defp day_limit!(nil), do: nil
  defp day_limit!(limit) when is_number(limit) and limit > 0, do: limit

  defp day_limit!(limit) do
    raise ArgumentError, "day_limit must be a positive number or nil, got: #{inspect(limit)}"
  end

  defp ignore!(opts) do
    case Keyword.get(opts, :ignore, []) do
      [] -> []
      periods -> periods!(periods, :ignore)
    end
  end

  defp ignored?([], _periods), do: false
  defp ignored?(ignore, periods), do: Enum.all?(periods, &(&1 in ignore))

  defp power!(power) when is_number(power) and power > 0.5 and power < 1, do: power

  defp power!(power) do
    raise ArgumentError, "power must be between 0.5 and 1, got: #{inspect(power)}"
  end

  defp periods!(periods, name) do
    list = if is_list(periods) or is_struct(periods, Range), do: Enum.to_list(periods), else: []

    if list == [] or not Enum.all?(list, &(is_integer(&1) and &1 > 0)) do
      raise ArgumentError,
            "#{name} must be a non-empty list or range of positive integers, got: #{inspect(periods)}"
    end

    list |> Enum.uniq() |> Enum.sort()
  end

  defp refit_options!(false), do: nil
  defp refit_options!(true), do: []

  defp refit_options!(opts) do
    if not Keyword.keyword?(opts) do
      raise ArgumentError, "refit must be a boolean or a keyword list, got: #{inspect(opts)}"
    end

    validate_options!(opts, [:num_samples, :burn_in])
    opts
  end

  defp validate_options!(opts, allowed) do
    case opts |> Keyword.drop(allowed) |> Keyword.keys() do
      [] -> :ok
      unknown -> raise ArgumentError, "unknown options: #{inspect(unknown)}"
    end
  end

  defp validate_spec!(%ModelSpec{regression: %{mode: :spike_and_slab}}) do
    raise ArgumentError,
          "spike-and-slab specs have no fixed-variance forecast; " <>
            "choose the controls first and use a :dynamic regression"
  end

  defp validate_spec!(%ModelSpec{} = spec), do: ModelSpec.validate!(spec)

  defp validate_spec!(other) do
    raise ArgumentError, "expected a BstsNx.ModelSpec, got: #{inspect(other)}"
  end

  # The sampler warns about missing observations. Here the caller asked for them,
  # and refitting would repeat the warning for every simulation.
  defp without_gap_warnings([], fun), do: fun.()

  defp without_gap_warnings(_ignore, fun) do
    level = Logger.get_process_level(self())
    Logger.put_process_level(self(), :error)

    try do
      fun.()
    after
      if level,
        do: Logger.put_process_level(self(), level),
        else: Logger.delete_process_level(self())
    end
  end

  # The sampler needs exactly one observation row per observation, while a
  # planning spec also carries rows for the future.
  defp trim_schedule(spec, count) do
    schedule = ObservationSchedule.from_model_spec(spec.h, Nx.axis_size(spec.f, 0))

    case ObservationSchedule.kind(schedule) do
      :static -> spec
      :time_varying -> %{spec | h: ObservationSchedule.slice(schedule, 0, count)}
    end
  end

  # Ignored positions are never used, so whatever they hold becomes 0.0.
  defp history_list!(values, name \\ "history", ignore \\ [])

  defp history_list!(%Nx.Tensor{} = values, name, ignore) do
    values |> Nx.to_flat_list() |> history_list!(name, ignore)
  end

  defp history_list!([_ | _] = values, name, ignore) do
    values =
      if ignore == [] do
        values
      else
        values
        |> Enum.with_index(1)
        |> Enum.map(fn {value, period} -> if period in ignore, do: 0.0, else: value end)
      end

    if not Enum.all?(values, &is_number/1) do
      raise ArgumentError, "#{name} must contain only numbers; impute missing values first"
    end

    values
  end

  defp history_list!(_values, name, _ignore) do
    raise ArgumentError, "#{name} must be a non-empty list or tensor of numbers"
  end
end
