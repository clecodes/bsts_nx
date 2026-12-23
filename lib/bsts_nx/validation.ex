defmodule BstsNx.Validation do
  @moduledoc """
  Statistical validation suite for BSTS model quality.

  Provides six independent checks that test different assumptions of a
  Bayesian Structural Time Series lift estimation pipeline:

  1. **Prediction error** (RMSE & MAPE) — baseline fit quality
  2. **CI coverage** — uncertainty calibration
  3. **Durbin-Watson** — residual autocorrelation
  4. **Placebo test** — false positive detection
  5. **Effect stability** — sensitivity to window perturbation
  6. **Assess** — aggregate pass/warn/fail verdicts

  Use `evaluate/1` to assemble evidence and verdicts in one call, or use the
  individual checks below when only a single statistic is needed.

  The first three functions operate on Nx tensors directly. The placebo and
  stability functions accept callback functions so callers can plug in any
  estimator (Kalman filter, seasonal regression, etc.) without this module
  depending on those implementations.
  """

  @doc """
  Evaluates model-quality evidence and returns details, residuals, and verdicts.

  The request requires `:actual` and `:baseline` rank-1 Nx tensors of equal
  length and `:indices`, a list of zero-based positions evaluated in the given
  order. Prediction error and Durbin-Watson are always requested; the existing
  checks return nil when there are too few indices.

  Optional request entries (omitted or nil means skipped):

    * `:coverage` — a map with `:state_variances` and `:obs_variance`, plus
      optional `:h` (default 1.0) and `:confidence_level` (default 0.95).
      These have the same meanings as `coverage/7`. Supplied variance and h
      shapes, scalar observation variance, and confidence range are checked
      even when evaluation indices are empty.
    * `:placebo` — a map with `:sessions`, `:on_air_indices`, and
      `:estimate_fn`, as accepted by `placebo_test/3`. Its indices are separate
      from the evaluation indices and remain zero-based.
    * `:effect_stability` — a map with `:main_lift`, `:estimate_at_window_fn`,
      `:window`, and optional `:delta` (default 5), as in `effect_stability/4`.

  Refits run synchronously: placebo at most once (subject to its existing
  short-period rule), then stability twice. Callback exceptions propagate;
  this function does not select, retry, or replace an estimator. Supplied
  configurations must contain their required keys; they are never silently
  treated as skipped.

  Returns `%{details: map, verdicts: map, residuals: tensor}`. Details always
  contain the five check names; skipped evidence is nil and its verdict is
  `:skip`. Verdicts use `assess/1` unchanged and do not establish release
  readiness. Residuals cover the entire input, not just the selected indices.
  """
  @spec evaluate(map()) :: %{details: map(), verdicts: map(), residuals: Nx.t()}
  def evaluate(%{actual: actual, baseline: baseline, indices: indices} = request) do
    validate_evaluation_inputs!(actual, baseline, indices)

    residuals = Nx.subtract(actual, baseline)
    prediction = prediction_error(actual, baseline, indices)
    coverage = evaluate_coverage(request[:coverage], actual, baseline, indices)
    dw = durbin_watson(residuals, indices)
    placebo = evaluate_placebo(request[:placebo])
    stability = evaluate_stability(request[:effect_stability])

    details = %{
      prediction_error: prediction,
      coverage: coverage,
      durbin_watson: dw,
      placebo: placebo,
      effect_stability: stability
    }

    %{details: details, verdicts: assess(details), residuals: residuals}
  end

  defp validate_evaluation_inputs!(actual, baseline, indices) do
    unless Nx.rank(actual) == 1 and Nx.shape(actual) == Nx.shape(baseline) do
      raise ArgumentError, "actual and baseline must be rank-1 tensors of equal length"
    end

    count = Nx.size(actual)

    unless is_list(indices) and
             Enum.all?(indices, &(is_integer(&1) and &1 >= 0 and &1 < count)) do
      raise ArgumentError, "indices must be zero-based positions within actual and baseline"
    end
  end

  defp evaluate_coverage(nil, _actual, _baseline, _indices), do: nil

  defp evaluate_coverage(config, actual, baseline, indices) do
    state_variances = Map.fetch!(config, :state_variances)
    obs_variance = Map.fetch!(config, :obs_variance)
    h = Map.get(config, :h, 1.0)
    confidence_level = Map.get(config, :confidence_level, 0.95)

    unless match?(%Nx.Tensor{}, state_variances) and
             Nx.shape(state_variances) == Nx.shape(actual) do
      raise ArgumentError, "coverage state_variances must match the actual vector shape"
    end

    unless evaluation_scalar?(obs_variance) do
      raise ArgumentError, "coverage obs_variance must be a number or scalar tensor"
    end

    unless evaluation_scalar?(h) or
             (match?(%Nx.Tensor{}, h) and Nx.shape(h) == Nx.shape(actual)) do
      raise ArgumentError, "coverage h must be scalar or match the actual vector shape"
    end

    unless is_number(confidence_level) and confidence_level > 0 and confidence_level < 1 do
      raise ArgumentError, "coverage confidence_level must be in (0, 1)"
    end

    coverage(actual, baseline, state_variances, obs_variance, indices, h,
      confidence_level: confidence_level
    )
  end

  defp evaluation_scalar?(%Nx.Tensor{} = tensor), do: Nx.rank(tensor) == 0
  defp evaluation_scalar?(value), do: is_number(value)

  defp evaluate_placebo(nil), do: nil

  defp evaluate_placebo(config) do
    placebo_test(
      Map.fetch!(config, :sessions),
      Map.fetch!(config, :on_air_indices),
      Map.fetch!(config, :estimate_fn)
    )
  end

  defp evaluate_stability(nil), do: nil

  defp evaluate_stability(config) do
    effect_stability(
      Map.fetch!(config, :main_lift),
      Map.fetch!(config, :estimate_at_window_fn),
      Map.fetch!(config, :window),
      Map.get(config, :delta, 5)
    )
  end

  @relative_effect_epsilon 1.0e-10

  @typedoc "Source used when constructing a fixed process-variance matrix from q_specs."
  @type fixed_variance_source :: :initial_or_prior | :prior_mean

  # -------------------------------------------------------------------
  # Shared helpers
  # -------------------------------------------------------------------

  @doc """
  Validates that `alpha` is in the open interval `(0, 1)`.

  Returns `:ok` when valid. Raises `ArgumentError` with the supplied message
  prefix when invalid, allowing callers to preserve existing public wording.
  """
  @spec validate_alpha!(any(), String.t()) :: :ok
  def validate_alpha!(alpha, message \\ "alpha must be in (0, 1)") do
    if not finite_number?(alpha) or alpha <= 0 or alpha >= 1 do
      raise ArgumentError, "#{message}, got: #{inspect(alpha)}"
    end

    :ok
  end

  @doc """
  Validates 1-based inclusive pre/post periods against an observation count.
  """
  @spec validate_study_periods!(
          non_neg_integer(),
          pos_integer(),
          pos_integer(),
          pos_integer(),
          pos_integer()
        ) :: :ok
  def validate_study_periods!(obs_count, pre_start, pre_end, post_start, post_end) do
    if pre_start < 1 or pre_end < pre_start do
      raise ArgumentError, "invalid pre_period: must satisfy 1 <= start <= end"
    end

    if pre_end > obs_count do
      raise ArgumentError,
            "pre_period end (#{pre_end}) extends beyond observations (#{obs_count})"
    end

    if post_end > obs_count do
      raise ArgumentError,
            "post_period end (#{post_end}) extends beyond observations (#{obs_count})"
    end

    if post_start <= pre_end or post_end < post_start do
      raise ArgumentError, "post_period must satisfy pre_end < start <= end"
    end

    :ok
  end

  @doc """
  Shapes attribution options shared by operational and pipeline callers.

  `:shapley_samples` is a compatibility alias for `:n_samples`; an explicit
  `:n_samples` wins when both are present.
  """
  @spec attribution_options(keyword()) :: keyword()
  def attribution_options(opts) do
    opts
    |> Keyword.take([:alpha, :shapley_samples, :n_samples, :decay, :key, :value_fn_mode])
    |> map_shapley_samples()
  end

  @doc """
  Computes `cumulative_effect / baseline_sum` using the project-wide
  zero-baseline convention.

  When the baseline sum is near zero, returns `0.0`.
  """
  @spec relative_effect(number(), number()) :: float()
  def relative_effect(cumulative_effect, baseline_sum) do
    if abs(baseline_sum) > @relative_effect_epsilon do
      cumulative_effect / baseline_sum
    else
      0.0
    end
  end

  @doc """
  Computes relative effects for paired cumulative effects and baselines.
  """
  @spec relative_effects([number()], [number()]) :: [float()]
  def relative_effects(cumulative_effects, baseline_sums)
      when is_list(cumulative_effects) and is_list(baseline_sums) do
    cumulative_effects
    |> Enum.zip(baseline_sums)
    |> Enum.map(fn {cumulative_effect, baseline_sum} ->
      relative_effect(cumulative_effect, baseline_sum)
    end)
  end

  @doc """
  Builds a relative-effect summary map from cumulative effect statistics.
  """
  @spec relative_effect_summary(number(), number(), number(), number()) :: map()
  def relative_effect_summary(cumulative_mean, cumulative_sd, baseline_sum, z) do
    rel_mean = relative_effect(cumulative_mean, baseline_sum)

    rel_sd =
      if abs(baseline_sum) > @relative_effect_epsilon do
        cumulative_sd / abs(baseline_sum)
      else
        0.0
      end

    %{
      mean: rel_mean,
      sd: rel_sd,
      lower: rel_mean - z * rel_sd,
      upper: rel_mean + z * rel_sd
    }
  end

  @doc """
  Computes a fixed variance from inverse-gamma prior parameters.
  """
  @spec fixed_variance_from_prior(number() | Nx.t(), number() | Nx.t()) :: float()
  def fixed_variance_from_prior(prior_shape, prior_scale) do
    shape = numeric_value(prior_shape)
    scale = numeric_value(prior_scale)
    scale / max(shape - 1.0, 0.5)
  end

  @doc """
  Computes a fixed process variance from a q_spec.

  With `:initial_or_prior`, the explicit `:initial` value is used when it is
  numeric; otherwise this falls back to the prior-derived fixed variance.
  With `:prior_mean`, the prior-derived fixed variance is always used.
  """
  @spec fixed_variance_from_q_spec(map(), fixed_variance_source()) :: float()
  def fixed_variance_from_q_spec(q_spec, source \\ :initial_or_prior)

  def fixed_variance_from_q_spec(%{initial: initial}, :initial_or_prior)
      when is_number(initial) do
    initial * 1.0
  end

  def fixed_variance_from_q_spec(%{initial: %Nx.Tensor{} = initial}, :initial_or_prior) do
    numeric_value(initial)
  end

  def fixed_variance_from_q_spec(q_spec, :initial_or_prior) when is_map(q_spec) do
    fixed_variance_from_q_spec(q_spec, :prior_mean)
  end

  def fixed_variance_from_q_spec(
        %{prior_shape: prior_shape, prior_scale: prior_scale},
        :prior_mean
      ) do
    fixed_variance_from_prior(prior_shape, prior_scale)
  end

  def fixed_variance_from_q_spec(_q_spec, source) do
    raise ArgumentError,
          "fixed variance source must be :initial_or_prior or :prior_mean, got: #{inspect(source)}"
  end

  @doc """
  Builds a diagonal fixed Q matrix from q_specs.

  Dimensions without a q_spec receive variance `0.0`.
  """
  @spec fixed_q_matrix([map()], pos_integer(), keyword()) :: Nx.t()
  def fixed_q_matrix(q_specs, state_dim, opts \\ [])

  def fixed_q_matrix(q_specs, state_dim, opts)
      when is_list(q_specs) and is_integer(state_dim) and state_dim > 0 do
    source = Keyword.get(opts, :source, :initial_or_prior)

    q_diag_map =
      q_specs
      |> validate_fixed_q_specs!(state_dim)
      |> Enum.map(fn q_spec ->
        {Map.fetch!(q_spec, :dim_index), fixed_variance_from_q_spec(q_spec, source)}
      end)
      |> Map.new()

    0..(state_dim - 1)
    |> Enum.map(fn dim -> Map.get(q_diag_map, dim, 0.0) end)
    |> Nx.tensor(type: {:f, 64})
    |> Nx.make_diagonal()
  end

  def fixed_q_matrix(_q_specs, state_dim, _opts) do
    raise ArgumentError, "state_dim must be a positive integer, got: #{inspect(state_dim)}"
  end

  @doc """
  Validates half-open spot windows against a post-period or series length.

  Empty windows (`window_start == window_end`) are rejected because they encode
  no observable exposure window.
  """
  @spec validate_spot_windows!([map()], non_neg_integer(), keyword()) :: :ok
  def validate_spot_windows!(spots, limit, opts \\ []) when is_list(spots) do
    context = Keyword.get(opts, :context, :post_period)

    Enum.each(spots, fn spot ->
      if spot.window_start < 0 or spot.window_end > limit do
        raise ArgumentError, spot_window_bounds_message(spot, limit, context)
      end

      if spot.window_start > spot.window_end do
        raise ArgumentError,
              "spot #{spot.id} has window_start (#{spot.window_start}) > " <>
                "window_end (#{spot.window_end})"
      end

      if spot.window_start == spot.window_end do
        raise ArgumentError,
              "spot #{spot.id} has empty window [#{spot.window_start}, #{spot.window_end}); " <>
                "window_start must be less than window_end"
      end
    end)

    :ok
  end

  defp validate_fixed_q_specs!(q_specs, state_dim) do
    dim_indices =
      Enum.map(q_specs, fn q_spec ->
        dim_index = Map.fetch!(q_spec, :dim_index)

        if not is_integer(dim_index) or dim_index < 0 or dim_index >= state_dim do
          raise ArgumentError,
                "q_specs dim_index must be in [0, #{state_dim - 1}], got: #{inspect(dim_index)}"
        end

        dim_index
      end)

    if length(Enum.uniq(dim_indices)) != length(dim_indices) do
      raise ArgumentError, "q_specs dim_index values must be unique, got: #{inspect(dim_indices)}"
    end

    q_specs
  end

  defp spot_window_bounds_message(spot, limit, :series) do
    "spot #{spot.id} window [#{spot.window_start}, #{spot.window_end}) " <>
      "is out of bounds for series of length #{limit}"
  end

  defp spot_window_bounds_message(spot, limit, _context) do
    "spot #{spot.id} window [#{spot.window_start}, #{spot.window_end}) " <>
      "is outside the post period (0..#{limit})"
  end

  defp numeric_value(%Nx.Tensor{} = tensor), do: Nx.to_number(tensor)
  defp numeric_value(value) when is_number(value), do: value * 1.0

  defp finite_number?(value) when is_number(value) do
    value == value and abs(value) < 1.0e300
  end

  defp finite_number?(_value), do: false

  defp map_shapley_samples(opts) do
    case Keyword.pop(opts, :shapley_samples) do
      {nil, rest} -> rest
      {value, rest} -> Keyword.put_new(rest, :n_samples, value)
    end
  end

  # -------------------------------------------------------------------
  # 1. Prediction Error
  # -------------------------------------------------------------------

  @doc """
  Computes prediction error metrics on indexed positions.

  `actual` and `baseline` are 1-D Nx tensors of the same length.
  `indices` is a list of 0-based integer positions (typically off-air minutes).

  Returns `%{rmse: float, mape: float, n: integer}` or `nil` when `indices`
  is empty.

  Note: The MAPE denominator is floored at 1.0 to avoid division by zero.
  For time series with values predominantly in [0, 1] (proportions,
  probabilities), MAPE effectively reduces to MAE. Consider using RMSE
  as the primary metric in such cases.
  """
  @spec prediction_error(Nx.Tensor.t(), Nx.Tensor.t(), [non_neg_integer()]) ::
          %{rmse: float(), mape: float(), n: integer()} | nil
  def prediction_error(_actual, _baseline, []), do: nil

  def prediction_error(actual, baseline, indices) when is_list(indices) do
    idx = Nx.tensor(indices, type: {:s, 64})
    a = Nx.take(actual, idx)
    b = Nx.take(baseline, idx)
    errors = Nx.subtract(a, b)

    rmse = errors |> Nx.multiply(errors) |> Nx.mean() |> Nx.sqrt() |> Nx.to_number()

    # MAPE: floor denominator at 1.0 to avoid division by zero
    abs_actual = a |> Nx.abs() |> Nx.max(1.0)
    mape = Nx.abs(errors) |> Nx.divide(abs_actual) |> Nx.mean() |> Nx.to_number()

    %{rmse: rmse, mape: mape, n: length(indices)}
  end

  # -------------------------------------------------------------------
  # 2. CI Coverage
  # -------------------------------------------------------------------

  @doc """
  Computes what fraction of actual values fall within the model's CI.

  `actual` and `baseline` are 1-D Nx tensors. `state_variances` is a 1-D
  tensor of filtered/smoothed state covariances. `obs_variance` is a scalar
  (float or 0-D tensor). `indices` selects which positions to evaluate.
  `h` is the observation coefficient (scalar or 1-D tensor); defaults to 1.0.
  When `h` is a 1-D tensor, the values at the given `indices` are used.

  ## Options

  - `:confidence_level` — CI confidence level as a float 0-1 (default: 0.95).
    The CI half-width is `z * sqrt(h^2 * state_variance + obs_variance)` where
    `z` is derived from the confidence level via the inverse normal CDF.

  Returns `%{pct: float, n_covered: integer, n_total: integer}` or `nil`
  when `indices` is empty.
  """
  @spec coverage(
          Nx.Tensor.t(),
          Nx.Tensor.t(),
          Nx.Tensor.t(),
          float() | Nx.Tensor.t(),
          [non_neg_integer()],
          number() | Nx.Tensor.t(),
          keyword()
        ) :: %{pct: float(), n_covered: integer(), n_total: integer()} | nil
  def coverage(actual, baseline, state_variances, obs_variance, indices, h \\ 1.0, opts \\ [])
  def coverage(_actual, _baseline, _state_variances, _obs_variance, [], _h, _opts), do: nil

  def coverage(actual, baseline, state_variances, obs_variance, indices, h, opts)
      when is_list(indices) do
    confidence_level = Keyword.get(opts, :confidence_level, 0.95)
    alpha = 1.0 - confidence_level
    z = z_score(alpha)

    idx = Nx.tensor(indices, type: {:s, 64})
    a = Nx.take(actual, idx)
    b = Nx.take(baseline, idx)

    h_vals =
      case h do
        h when is_number(h) -> h
        %Nx.Tensor{} = ht -> if Nx.rank(ht) == 0, do: Nx.to_number(ht), else: Nx.take(ht, idx)
      end

    h_sq = if is_number(h_vals), do: h_vals * h_vals, else: Nx.multiply(h_vals, h_vals)
    scaled_vars = state_variances |> Nx.take(idx) |> Nx.multiply(h_sq)
    sds = scaled_vars |> Nx.add(obs_variance) |> Nx.sqrt()

    lower = Nx.subtract(b, Nx.multiply(z, sds))
    upper = Nx.add(b, Nx.multiply(z, sds))

    within =
      Nx.logical_and(
        Nx.greater_equal(a, lower),
        Nx.less_equal(a, upper)
      )

    n_covered = within |> Nx.sum() |> Nx.to_number() |> round()
    n_total = length(indices)

    %{pct: n_covered / max(n_total, 1), n_covered: n_covered, n_total: n_total}
  end

  @doc """
  Two-tailed z-score for significance level alpha.

  Delegates to the shared z-score helper. Returns `z` such that
  `P(-z < Z < z) = 1 - alpha` for a standard normal `Z`.

  ## Examples

      iex> BstsNx.Validation.z_score(0.05)
      1.959964
  """
  @spec z_score(float()) :: float()
  defdelegate z_score(alpha), to: BstsNx.Utils

  # -------------------------------------------------------------------
  # 3. Durbin-Watson
  # -------------------------------------------------------------------

  @doc """
  Computes the Durbin-Watson statistic on residuals at the given indices.

  `residuals` is a 1-D Nx tensor. `indices` selects which positions to use
  (typically off-air minutes). Requires at least 3 indices; returns `nil`
  otherwise.

  Returns `%{statistic: float, n: integer}`.
  """
  @spec durbin_watson(Nx.Tensor.t(), [non_neg_integer()]) ::
          %{statistic: float(), n: integer()} | nil
  def durbin_watson(_residuals, indices) when length(indices) < 3, do: nil

  def durbin_watson(residuals, indices) when is_list(indices) do
    idx = Nx.tensor(indices, type: {:s, 64})
    r = Nx.take(residuals, idx)
    n = Nx.size(r)

    r_prev = Nx.slice(r, [0], [n - 1])
    r_curr = Nx.slice(r, [1], [n - 1])
    diffs = Nx.subtract(r_curr, r_prev)

    numerator = diffs |> Nx.multiply(diffs) |> Nx.sum() |> Nx.to_number()
    denominator = r |> Nx.multiply(r) |> Nx.sum() |> Nx.to_number()

    statistic = if denominator > 0, do: numerator / denominator, else: 2.0

    %{statistic: statistic, n: length(indices)}
  end

  # -------------------------------------------------------------------
  # 4. Placebo Test
  # -------------------------------------------------------------------

  @doc """
  Runs a placebo (in-time) test to detect false positives.

  Places a fake intervention window of the same size as `on_air_indices`
  in the middle of the pre-period and runs `estimate_fn` on it.

  `sessions` is a plain Elixir list of numbers (one per time step).
  `on_air_indices` is a sorted list of 0-based integer indices.
  `estimate_fn` is a callback `fn(sessions, placebo_indices) -> result`
  where `result` must contain `:lift_sessions`, `:lift_pct`, and
  `:lift_ci95` (with `:lower`, `:upper`, `:sd`).

  Returns `nil` when the pre-period is too short (< 2x on-air length).
  """
  @spec placebo_test(
          [number()],
          [non_neg_integer()],
          (list(), list() -> map())
        ) :: map() | nil
  def placebo_test(sessions, on_air_indices, estimate_fn)
      when is_list(sessions) and is_list(on_air_indices) and is_function(estimate_fn, 2) do
    n_on_air = length(on_air_indices)
    t = length(sessions)

    if n_on_air == 0 or t == 0 do
      nil
    else
      on_air_set = MapSet.new(on_air_indices)

      # Gather pre-period indices (all indices NOT in on-air set)
      pre_indices =
        0..(t - 1)
        |> Enum.filter(fn i -> not MapSet.member?(on_air_set, i) end)
        |> Enum.sort()

      if length(pre_indices) < 2 * n_on_air do
        nil
      else
        # Pick a contiguous block from the middle of the pre-period
        mid = div(length(pre_indices), 2)
        start_pos = max(0, mid - div(n_on_air, 2))
        placebo_indices = Enum.slice(pre_indices, start_pos, n_on_air)

        result = estimate_fn.(sessions, placebo_indices)

        ci = result.lift_ci95
        is_significant = ci.lower > 0.0 or ci.upper < 0.0

        %{
          lift: result.lift_sessions,
          lift_pct: result.lift_pct,
          ci95: ci,
          is_significant: is_significant
        }
      end
    end
  end

  # -------------------------------------------------------------------
  # 5. Effect Stability
  # -------------------------------------------------------------------

  @doc """
  Tests whether the lift estimate is robust to small window perturbations.

  `main_lift` is the lift (in sessions) from the primary estimation.
  `estimate_at_window_fn` is a callback `fn(window_minutes) -> lift_sessions`
  that re-runs the estimator at a different window width.
  `window` is the current window width in minutes.
  `delta` is the perturbation size (default: 5 minutes).

  Returns a map with the base, perturbed lifts, and max percentage change.
  """
  @spec effect_stability(float(), (integer() -> float()), integer(), integer()) :: map()
  def effect_stability(main_lift, estimate_at_window_fn, window, delta \\ 5)
      when is_function(estimate_at_window_fn, 1) do
    low_window = max(5, window - delta)
    high_window = window + delta

    low_lift = estimate_at_window_fn.(low_window)
    high_lift = estimate_at_window_fn.(high_window)

    max_pct_change =
      if abs(main_lift) > 0.01 do
        max(abs(low_lift - main_lift), abs(high_lift - main_lift)) / abs(main_lift)
      else
        0.0
      end

    %{
      lift_base: main_lift,
      lift_low: low_lift,
      lift_high: high_lift,
      max_pct_change: max_pct_change,
      window_low: low_window,
      window_high: high_window
    }
  end

  # -------------------------------------------------------------------
  # 6. Assess (aggregate verdicts)
  # -------------------------------------------------------------------

  @doc """
  Applies pass/warn/fail thresholds to a map of validation results.

  Expects a map with optional keys: `:prediction_error`, `:coverage`,
  `:durbin_watson`, `:placebo`, `:effect_stability`. Each may be `nil`
  (skipped) or the result map from the corresponding function above.

  Returns a map of `{check_name, :pass | :warn | :fail}`.

  Thresholds (from the BSTS validation methodology):
  - MAPE: <= 10% pass, <= 20% warn, > 20% fail
  - Coverage: 85-99% pass, 80-85% or 99-100% warn, <80% fail
  - DW: 1.5-2.5 pass, 1.0-1.5 or 2.5-3.0 warn, outside fail
  - Placebo: CI includes zero AND |lift_pct| < 5% pass
  - Stability: max_pct_change <= 10% pass, <= 25% warn, > 25% fail
  """
  @spec assess(map()) :: map()
  def assess(results) when is_map(results) do
    %{
      prediction_error: assess_prediction_error(results[:prediction_error]),
      coverage: assess_coverage(results[:coverage]),
      durbin_watson: assess_durbin_watson(results[:durbin_watson]),
      placebo: assess_placebo(results[:placebo]),
      effect_stability: assess_effect_stability(results[:effect_stability])
    }
  end

  defp assess_prediction_error(nil), do: :skip
  defp assess_prediction_error(%{mape: mape}) when mape <= 0.10, do: :pass
  defp assess_prediction_error(%{mape: mape}) when mape <= 0.20, do: :warn
  defp assess_prediction_error(%{mape: _}), do: :fail

  defp assess_coverage(nil), do: :skip
  defp assess_coverage(%{pct: pct}) when pct >= 0.85 and pct <= 0.99, do: :pass
  defp assess_coverage(%{pct: pct}) when pct >= 0.80 and pct < 0.85, do: :warn
  defp assess_coverage(%{pct: pct}) when pct > 0.99 and pct <= 1.0, do: :warn
  defp assess_coverage(%{pct: _}), do: :fail

  defp assess_durbin_watson(nil), do: :skip
  defp assess_durbin_watson(%{statistic: dw}) when dw >= 1.5 and dw <= 2.5, do: :pass
  defp assess_durbin_watson(%{statistic: dw}) when dw >= 1.0 and dw < 1.5, do: :warn
  defp assess_durbin_watson(%{statistic: dw}) when dw > 2.5 and dw <= 3.0, do: :warn
  defp assess_durbin_watson(%{statistic: _}), do: :fail

  defp assess_placebo(nil), do: :skip

  defp assess_placebo(%{is_significant: sig, lift_pct: pct}) do
    if not sig and abs(pct) < 0.05, do: :pass, else: :fail
  end

  defp assess_effect_stability(nil), do: :skip
  defp assess_effect_stability(%{max_pct_change: c}) when c <= 0.10, do: :pass
  defp assess_effect_stability(%{max_pct_change: c}) when c <= 0.25, do: :warn
  defp assess_effect_stability(%{max_pct_change: _}), do: :fail

  # -------------------------------------------------------------------
  # 7. Known Lift Injection (calibration test)
  # -------------------------------------------------------------------

  @doc """
  Calibration test: injects a known effect and checks recovery.

  Generates synthetic data with a known `true_lift` added uniformly
  to the post-period, runs CausalImpact estimation, and checks whether
  the true cumulative effect falls within the posterior credible interval.

  ## Options
    - `:n_pre` — pre-period length (default: 100)
    - `:n_post` — post-period length (default: 20)
    - `:base_level` — baseline level of the series (default: 100.0)
    - `:noise_sd` — observation noise SD (default: 2.0)
    - `:num_samples` — MCMC samples (default: 200)
    - `:burn_in` — burn-in (default: 100)
    - `:seed` — PRNG seed for data generation
    - `:mcmc_seed` — optional PRNG seed for MCMC (default: `seed + 1`)
    - `:credible_level` — CI level, 0.0 to 1.0 (default: 0.95)
  """
  @spec known_lift_injection(float(), BstsNx.ModelSpec.t(), keyword()) :: map()
  def known_lift_injection(true_lift, %BstsNx.ModelSpec{} = spec, opts \\ []) do
    n_pre = Keyword.get(opts, :n_pre, 100)
    n_post = Keyword.get(opts, :n_post, 20)
    base_level = Keyword.get(opts, :base_level, 100.0)
    noise_sd = Keyword.get(opts, :noise_sd, 2.0)
    num_samples = Keyword.get(opts, :num_samples, 200)
    burn_in = Keyword.get(opts, :burn_in, 100)
    seed = Keyword.get(opts, :seed, 42)
    mcmc_seed = Keyword.get(opts, :mcmc_seed, seed + 1)
    credible_level = Keyword.get(opts, :credible_level, 0.95)

    BstsNx.Utils.validate_positive_integer!("n_pre", n_pre)
    BstsNx.Utils.validate_positive_integer!("n_post", n_post)
    BstsNx.Utils.validate_positive_integer!("num_samples", num_samples)

    if not is_integer(burn_in) or burn_in < 0 do
      raise ArgumentError, "burn_in must be a non-negative integer, got: #{inspect(burn_in)}"
    end

    if not is_number(noise_sd) or noise_sd < 0.0 do
      raise ArgumentError, "noise_sd must be a non-negative number, got: #{inspect(noise_sd)}"
    end

    if not is_number(credible_level) or credible_level <= 0.0 or credible_level >= 1.0 do
      raise ArgumentError,
            "credible_level must be a number in (0, 1), got: #{inspect(credible_level)}"
    end

    # Use functional :rand.seed_s to avoid mutating the process dictionary,
    # which would cause interference in concurrent ExUnit async tests.
    rng = :rand.seed_s(:exsss, {seed, seed + 1, seed + 2})

    # Generate pre-period: y_t = base_level + noise
    {pre, rng} =
      Enum.map_reduce(1..n_pre, rng, fn _, state ->
        {n, state} = :rand.normal_s(state)
        {base_level + n * noise_sd, state}
      end)

    # Per-step lift spread uniformly across post-period
    per_step_lift = true_lift / n_post

    # Generate post-period: y_t = base_level + per_step_lift + noise
    {post, _rng} =
      Enum.map_reduce(1..n_post, rng, fn _, state ->
        {n, state} = :rand.normal_s(state)
        {base_level + per_step_lift + n * noise_sd, state}
      end)

    obs = pre ++ post

    # Run CausalImpact estimation
    mcmc_opts = [
      num_samples: num_samples,
      burn_in: burn_in,
      seed: mcmc_seed
    ]

    result =
      BstsNx.CausalImpact.estimate_structured(
        obs,
        {1, n_pre},
        {n_pre + 1, n_pre + n_post},
        spec,
        mcmc_opts
      )

    summary = BstsNx.CausalImpact.summary(result)

    # Compute credible interval from cumulative_effects samples
    cum_effects = result.cumulative_effects
    estimated_mean = summary.cumulative_effect.mean
    estimated_sd = summary.cumulative_effect.sd

    {lower, upper} = credible_interval(cum_effects, credible_level)

    covered = true_lift >= lower and true_lift <= upper

    relative_error = relative_error(estimated_mean, true_lift)

    %{
      true_lift: true_lift,
      estimated_mean: estimated_mean,
      estimated_sd: estimated_sd,
      lower: lower,
      upper: upper,
      covered: covered,
      relative_error: relative_error,
      n_pre: n_pre,
      n_post: n_post,
      num_samples: num_samples
    }
  end

  defp credible_interval(samples, level) do
    sorted = Enum.sort(samples)
    BstsNx.Utils.percentile_interval(sorted, length(sorted), 1.0 - level)
  end

  # Relative error is unstable when the ground-truth effect is near zero.
  # In that regime we report absolute error instead.
  defp relative_error(estimated_mean, true_lift) do
    if abs(true_lift) > 1.0e-6 do
      (estimated_mean - true_lift) / abs(true_lift)
    else
      estimated_mean - true_lift
    end
  end
end
