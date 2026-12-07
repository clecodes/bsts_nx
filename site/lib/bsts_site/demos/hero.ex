defmodule BstsSite.Demos.Hero do
  @moduledoc """
  The hub hero demo: the Operational fast lane answering the site's opening
  question on every slider drag, on a series with real structure (a slow
  trend plus a weekly rhythm).

  `prepare/0` precomputes model artifacts once per LiveView mount;
  `run/4` re-runs the counterfactual on every interaction. The structural
  decomposition depends only on the pre-campaign data, which the lift slider
  never touches, so callers may hand the previous one back via
  `decomposition:` to skip recomputing it.
  """

  alias BstsNx.{Components, KalmanFilter, Operational, Smoother}
  alias BstsSite.Demos.Scenarios

  # Slider bounds are the server-side contract: values outside are clamped.
  @lift_range 0..80
  @noise_step 4
  @noise_levels 1..12

  @pre_end 84
  @total 112

  # State layout of the composed spec: [level, slope, seasonal_1..seasonal_6].
  @level_index 0
  @seasonal_index 2

  def lift_range, do: @lift_range
  def noise_range, do: (@noise_levels.first * @noise_step)..(@noise_levels.last * @noise_step)
  def noise_step, do: @noise_step
  def pre_end, do: @pre_end

  @doc """
  Prepared artifacts keyed by the noise slider: the model's observation
  variance tracks the noise the visitor dials in, so cranking up noise
  genuinely widens the interval instead of just roughing up the line.
  """
  def prepare do
    Map.new(@noise_levels, fn level ->
      noise_sd = level * @noise_step
      {noise_sd, Operational.prepare(spec(noise_sd), {1, @pre_end}, {@pre_end + 1, @total})}
    end)
  end

  @doc "Local linear trend plus a 7-day seasonal, composed into one 8-state spec."
  def spec(noise_sd) do
    Components.compose_specs(
      Components.local_linear_trend_spec(
        initial_level: 420.0,
        initial_cov_level: 900.0,
        initial_cov_slope: 1.0,
        var_level: 1.0,
        var_slope: 0.001,
        obs_var: noise_sd * noise_sd * 1.0
      ),
      # compose_specs/2 takes the observation variance from the trend spec;
      # pass the same value here so the two bricks agree.
      Components.seasonal_spec(7,
        process_var: 0.2,
        initial_cov: 2500.0,
        obs_var: noise_sd * noise_sd * 1.0
      )
    )
  end

  @doc """
  The default view every visitor lands on. `DefaultCache` runs this twice
  under a defn compiler so the cached figure reports steady-state timing
  rather than compile time.
  """
  def default_run(prepared_by_noise), do: run(prepared_by_noise, 40, 16)

  def run(prepared_by_noise, lift_param, noise_param, opts \\ []) do
    lift = clamp(lift_param, @lift_range)
    noise_sd = snap_noise(noise_param)
    prepared = Map.fetch!(prepared_by_noise, noise_sd)
    scenario = Scenarios.hero(lift, noise_sd)

    result = Operational.run(prepared, scenario.observations, [], return: :lists)

    band_z = 1.96

    band =
      Enum.zip_with(
        [result.summary.baseline, result.counterfactual.variance],
        fn [mean, var] ->
          sd = :math.sqrt(max(var, 0.0))
          {mean - band_z * sd, mean + band_z * sd}
        end
      )

    decomposition =
      case Keyword.get(opts, :decomposition) do
        %{noise_sd: ^noise_sd} = cached -> cached
        _ -> cached_decomposition(prepared, scenario.observations, noise_sd)
      end

    %{
      scenario: scenario,
      lift: lift,
      noise_sd: noise_sd,
      observations: scenario.observations,
      counterfactual_mean: result.summary.baseline,
      band_lower: Enum.map(band, &elem(&1, 0)),
      band_upper: Enum.map(band, &elem(&1, 1)),
      point_effects: result.summary.point_effects,
      decomposition: decomposition,
      cumulative: result.summary.cumulative_effect,
      relative: result.summary.relative_effect,
      execution: result.execution,
      significant?: result.summary.cumulative_effect.lower > 0
    }
  end

  @doc """
  Splits the series into the structure the model learned: RTS-smoothed trend
  and weekly rhythm over the pre-campaign days, then the same two components
  rolled forward through the transition matrix with no further data. Their
  sum over the campaign window is the counterfactual mean.
  """
  def decompose(%Operational.Prepared{} = prepared, observations, noise_sd) do
    spec = prepared.spec
    pre_obs = Enum.take(observations, @pre_end)

    # Compiled filter + smoother: the same kernels the Operational lane
    # uses, so this stays fast under EXLA and tolerable on BinaryBackend.
    {filtered_xs, filtered_ps} =
      KalmanFilter.filter_defn_multi(
        Nx.tensor(pre_obs, type: {:f, 64}),
        prepared.f,
        spec.h,
        prepared.q,
        prepared.r,
        prepared.x0,
        prepared.p0
      )

    {smoothed_xs, _smoothed_ps} =
      Smoother.rts_defn_matrix(filtered_xs, filtered_ps, prepared.f, prepared.q)

    pre_states = Nx.to_list(smoothed_xs)

    # Past the last pre-campaign day there is no more data: the structure
    # just rolls forward through the transition matrix.
    f = Nx.to_list(prepared.f)

    {post_states, _} =
      Enum.map_reduce(1..(@total - @pre_end), List.last(pre_states), fn _, state ->
        next = Enum.map(f, fn row -> row |> Enum.zip_with(state, &(&1 * &2)) |> Enum.sum() end)
        {next, next}
      end)

    states = pre_states ++ post_states

    %{
      noise_sd: noise_sd,
      trend: Enum.map(states, &Enum.at(&1, @level_index)),
      weekly: Enum.map(states, &Enum.at(&1, @seasonal_index))
    }
  end

  # The pre-campaign series is fully determined by the noise level (fixed
  # seed, lift only touches campaign days), so there are exactly twelve
  # decompositions. Each is computed once per node and shared by every visitor.
  defp cached_decomposition(prepared, observations, noise_sd) do
    key = {__MODULE__, :decomposition, noise_sd}

    case :persistent_term.get(key, nil) do
      nil ->
        decomposition = decompose(prepared, observations, noise_sd)
        :persistent_term.put(key, decomposition)
        decomposition

      decomposition ->
        decomposition
    end
  end

  defp clamp(value, range), do: BstsSite.Demos.Params.clamp_int(value, range)

  defp snap_noise(value) do
    level = round(clamp(value, noise_range()) / @noise_step)
    min(max(level, @noise_levels.first), @noise_levels.last) * @noise_step
  end

  @doc "The code this demo runs, shown verbatim in the under-the-hood panel."
  def code_snippet do
    ~S"""
    # Snap two bricks together: a slow trend and a 7-day rhythm.
    spec =
      BstsNx.Components.compose_specs(
        BstsNx.Components.local_linear_trend_spec(
          initial_level: 420.0,
          initial_cov_level: 900.0,
          var_level: 1.0,
          var_slope: 0.001,
          obs_var: 256.0  # tracks the noise slider: sd²
        ),
        BstsNx.Components.seasonal_spec(7, process_var: 0.2, initial_cov: 2500.0)
      )

    # Prepare once, reuse across every slider drag.
    prepared = BstsNx.Operational.prepare(spec, {1, 84}, {85, 112})

    # Re-run per interaction. The baseline is forecast-first: the model
    # never sees campaign-period outcomes when projecting them.
    result = BstsNx.Operational.run(prepared, observations, [], return: :lists)

    result.summary.cumulative_effect
    #=> %{mean: ..., lower: ..., upper: ..., sd: ...}
    result.execution.method_used
    #=> :structured_forecast_filter

    # Fig. 3: filter and smooth the 84 pre-campaign days, then read the
    # trend (state 0) and weekly rhythm (state 2) out of the state vector.
    {xs, ps} =
      BstsNx.KalmanFilter.filter_defn_multi(
        Nx.tensor(Enum.take(observations, 84), type: {:f, 64}),
        prepared.f, spec.h, prepared.q, prepared.r, prepared.x0, prepared.p0
      )

    {smoothed, _covs} = BstsNx.Smoother.rts_defn_matrix(xs, ps, prepared.f, prepared.q)
    """
  end
end
