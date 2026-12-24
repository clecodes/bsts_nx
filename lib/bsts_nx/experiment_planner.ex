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
    * `:seed` or `:key` — PRNG control (default seed: 42)
  """
  @spec calibrate([number()] | Nx.t(), ModelSpec.t(), keyword()) :: ModelSpec.t()
  def calibrate(history, %ModelSpec{} = spec, opts \\ []) do
    validate_options!(opts, [:num_samples, :burn_in, :seed, :key])
    spec = validate_spec!(spec)
    history = history_list!(history)
    num_samples = Keyword.get(opts, :num_samples, 200)
    Utils.validate_positive_integer!("num_samples", num_samples)

    samples =
      GibbsSampler.sample_structured(history, trim_schedule(spec, length(history)), num_samples,
        burn_in: Keyword.get(opts, :burn_in, div(num_samples, 2)),
        key: key(opts),
        retain: :terminal
      )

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
    {baseline, sds} = forecast(prepared, history)
    baseline_sums = running_sum(baseline)
    effects = cumulative_effects!(opts, baseline_sums, durations, horizon)
    paths = simulate(spec, pre_count, horizon, opts)

    rows =
      Enum.map(durations, fn duration ->
        i = duration - 1
        sd = Enum.at(sds, i)
        effect = Enum.at(effects, i)
        direction = if effect < 0, do: -1.0, else: 1.0
        at_duration = Enum.map(paths, &Enum.at(&1, i))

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
    * `:alpha`, `:sims`, `:refit`, `:truth`, `:seed`, `:key` — as in `plan/3`

  ## Returns

    * `:looks` — for each look, `:single_look_rate` (checking only then) and
      `:any_look_rate` (checking then and at every earlier look)
    * `:final_look_rate` — false alarm rate when only the last look counts
    * `:any_look_rate` — false alarm rate when any look can stop the experiment
    * `:any_look_rate_se` — its simulation standard error
    * `:z` — the usual threshold for one look
    * `:adjusted_z` — the threshold that would hold the false alarm rate at
      `:alpha` across all of these looks. It is specific to this model,
      pre-period length and look schedule, and is itself a simulation estimate.
    * `:pre_count` — as given; `monitor/4` checks it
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
          alpha: float(),
          sims: pos_integer(),
          pre_count: pos_integer(),
          monitored:
            nil
            | %{
                detection_rate: float(),
                mean_look: float(),
                final_look_detection_rate: float()
              }
        }
  def peeking(%ModelSpec{} = spec, pre_count, opts \\ []) do
    validate_options!(opts, [:looks, :effect | simulation_options()])
    Utils.validate_positive_integer!("pre_count", pre_count)
    looks = periods!(Keyword.get(opts, :looks, 1..28), :looks)
    alpha = alpha!(opts)
    z = Utils.z_score(alpha)
    effect = opts |> Keyword.get(:effect) |> peeking_effect!()

    paths =
      spec
      |> simulate(pre_count, List.last(looks), opts)
      |> Enum.map(fn path ->
        path = List.to_tuple(path)
        Enum.map(looks, &elem(path, &1 - 1))
      end)

    abs_z = Enum.map(paths, &Enum.map(&1, fn {error, sd} -> abs(error) / sd end))
    running_max = Enum.map(abs_z, &Enum.scan(&1, fn value, highest -> max(value, highest) end))

    rows =
      [looks, exceedance_rates(abs_z, z), exceedance_rates(running_max, z)]
      |> Enum.zip_with(fn [look, single, any] ->
        %{look: look, single_look_rate: single, any_look_rate: any}
      end)

    last = List.last(rows)
    sims = length(abs_z)
    adjusted_z = running_max |> Enum.map(&List.last/1) |> upper_quantile(alpha)

    %{
      looks: rows,
      final_look_rate: last.single_look_rate,
      any_look_rate: last.any_look_rate,
      any_look_rate_se: standard_error(last.any_look_rate, sims),
      z: z,
      adjusted_z: adjusted_z,
      alpha: alpha,
      sims: sims,
      pre_count: pre_count,
      monitored: if(effect, do: monitored(paths, looks, effect, z, adjusted_z))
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
  threshold. Outcomes after the last completed look are ignored until the next.

  ## Returns

    * `:status` — `:effect_detected`, `:continue` (looks remain) or
      `:no_effect_detected` (the schedule is finished; this is not evidence that
      the effect is zero)
    * `:looks` — for each evaluated look, the cumulative `:effect` with its `:sd`,
      and `:lower` and `:upper` bounds at the adjusted threshold
    * `:next_look` — the next scheduled look, or `nil` when the experiment is over

  An effect that stops an experiment early tends to be overestimated, because
  stopping favours looks where the noise happened to help.
  """
  @spec monitor([number()] | Nx.t(), [number()] | Nx.t(), ModelSpec.t(), map()) :: %{
          status: :effect_detected | :continue | :no_effect_detected,
          looks: [
            %{look: pos_integer(), effect: float(), sd: float(), lower: float(), upper: float()}
          ],
          next_look: pos_integer() | nil
        }
  def monitor(history, outcomes, %ModelSpec{} = spec, %{
        adjusted_z: z,
        looks: schedule,
        pre_count: pre_count
      }) do
    history = history_list!(history)
    outcomes = if outcomes == [], do: [], else: history_list!(outcomes, "outcomes")

    if length(history) != pre_count do
      raise ArgumentError,
            "peeking was simulated for #{pre_count} pre-period observations, " <>
              "but history has #{length(history)}"
    end

    {due, remaining} =
      schedule |> Enum.map(& &1.look) |> Enum.split_while(&(&1 <= length(outcomes)))

    looks = evaluate_looks(history, outcomes, validate_spec!(spec), due, z)
    detected? = Enum.any?(looks, &crossed?/1)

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

  defp evaluate_looks(_history, _outcomes, _spec, [], _z), do: []

  defp evaluate_looks(history, outcomes, spec, due, z) do
    {baseline, sds} = spec |> prepare(length(history), List.last(due)) |> forecast(history)

    estimates =
      outcomes |> cumulative_errors(baseline) |> Enum.zip(sds) |> List.to_tuple()

    looks =
      Enum.map(due, fn look ->
        {effect, sd} = elem(estimates, look - 1)
        %{look: look, effect: effect, sd: sd, lower: effect - z * sd, upper: effect + z * sd}
      end)

    {before, from_crossing} = Enum.split_while(looks, &(not crossed?(&1)))
    before ++ Enum.take(from_crossing, 1)
  end

  defp crossed?(look), do: look.lower > 0 or look.upper < 0

  defp monitored(paths, looks, effect, z, adjusted_z) do
    direction = if effect < 0, do: -1.0, else: 1.0

    # Signed so that a positive score favours the true direction.
    scores =
      Enum.map(paths, fn path ->
        Enum.zip_with(path, looks, fn {error, sd}, look ->
          direction * (error + effect * look) / sd
        end)
      end)

    ends =
      Enum.map(scores, fn scores ->
        scores
        |> Enum.zip(looks)
        |> Enum.find({0.0, List.last(looks)}, fn {score, _look} -> abs(score) > adjusted_z end)
      end)

    %{
      detection_rate: rate(ends, fn {score, _look} -> score > 0 end),
      mean_look: Enum.sum_by(ends, &elem(&1, 1)) / length(ends),
      final_look_detection_rate: rate(scores, &(List.last(&1) > z))
    }
  end

  # ---------------------------------------------------------------------------
  # Simulation
  # ---------------------------------------------------------------------------

  # One path per simulated series: for every post-period length up to `horizon`,
  # the estimated cumulative effect (pure error, as nothing was planted) and the
  # standard deviation the analysis reports for it.
  defp simulate(spec, pre_count, horizon, opts) do
    spec = validate_spec!(spec)
    truth = opts |> Keyword.get(:truth, spec) |> validate_spec!()
    sims = Keyword.get(opts, :sims, 1000)
    Utils.validate_positive_integer!("sims", sims)
    refit = refit_options!(Keyword.get(opts, :refit, false))

    prepared = prepare(spec, pre_count, horizon)
    world = world(prepare(truth, pre_count, horizon))
    known_sds = if refit, do: nil, else: cumulative_sds(prepared)

    opts
    |> key()
    |> seeds(sims)
    |> Task.async_stream(
      fn seed ->
        {pre, post} = seed |> simulate_series(world) |> Enum.split(pre_count)

        {baseline, sds} =
          if refit do
            fitted = calibrate(pre, spec, Keyword.put(refit, :seed, elem(seed, 0)))
            forecast(prepare(fitted, pre_count, horizon), pre)
          else
            {baseline_mean(prepared, pre), known_sds}
          end

        post |> cumulative_errors(baseline) |> Enum.zip(sds)
      end,
      timeout: :infinity
    )
    |> Enum.map(fn {:ok, path} -> path end)
  end

  defp cumulative_errors(actual, baseline) do
    actual |> Enum.zip_with(baseline, &(&1 - &2)) |> running_sum()
  end

  defp prepare(spec, pre_count, horizon) do
    Operational.prepare(spec, {1, pre_count}, {pre_count + 1, pre_count + horizon})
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

    {means, _variances, cumulative} =
      Forward.forecast_moment_paths_defn(x, p, prepared.f, prepared.q, prepared.post_h, 0)

    {Nx.to_flat_list(means), standard_deviations(cumulative, prepared)}
  end

  # The covariance recursion never looks at the data, so with fixed variances
  # one pass serves every simulated series.
  defp cumulative_sds(prepared) do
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

  defp standard_deviations(cumulative, prepared) do
    obs_var = Nx.to_number(prepared.r)

    cumulative
    |> Nx.to_flat_list()
    |> Enum.with_index(1)
    |> Enum.map(fn {variance, count} -> :math.sqrt(variance + count * obs_var) end)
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

  # The sampler needs exactly one observation row per observation, while a
  # planning spec also carries rows for the future.
  defp trim_schedule(spec, count) do
    schedule = ObservationSchedule.from_model_spec(spec.h, Nx.axis_size(spec.f, 0))

    case ObservationSchedule.kind(schedule) do
      :static -> spec
      :time_varying -> %{spec | h: ObservationSchedule.slice(schedule, 0, count)}
    end
  end

  defp history_list!(values, name \\ "history")

  defp history_list!(%Nx.Tensor{} = values, name) do
    values |> Nx.to_flat_list() |> history_list!(name)
  end

  defp history_list!([_ | _] = values, name) do
    if not Enum.all?(values, &is_number/1) do
      raise ArgumentError, "#{name} must contain only numbers; impute missing values first"
    end

    values
  end

  defp history_list!(_values, name) do
    raise ArgumentError, "#{name} must be a non-empty list or tensor of numbers"
  end
end
