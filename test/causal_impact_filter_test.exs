defmodule BstsNx.CausalImpactFilterTest do
  use ExUnit.Case, async: true

  alias BstsNx.CausalImpact
  alias BstsNx.Components
  alias BstsNx.ObservationSchedule
  alias BstsNx.TestHelpers

  @emlx_backend? match?(EMLX.Backend, Nx.default_backend()) or
                   match?({EMLX.Backend, _}, Nx.default_backend())

  test "estimate_from_filter detects a constant uplift" do
    # 100 time steps: baseline of 10.0, then a +5.0 uplift on indices 50-79
    on_air = Enum.to_list(50..79)
    obs = TestHelpers.uplift_series(100, on_air, 10.0, 5.0)

    result =
      CausalImpact.estimate_from_filter(obs, on_air,
        q: 1.0e-3,
        r: 1.0e-3,
        x0: 10.0,
        p0: 1.0
      )

    assert is_map(result)
    assert is_list(result.actual)
    assert is_list(result.baseline)
    assert length(result.actual) == 30
    assert length(result.baseline) == 30
    assert length(result.baseline_variance) == 30
    assert result.obs_variance > 0.0
    assert result.cumulative_effect.cross_cov_included == true

    # All actual values should be 15.0
    Enum.each(result.actual, fn a -> assert_in_delta(a, 15.0, 0.1) end)

    # Cumulative lift should be approximately 30 * 5 = 150
    assert_in_delta(result.cumulative_effect.mean, 150.0, 10.0)
    assert result.cumulative_effect.mean > 0.0

    # CI should bracket the true effect
    assert result.cumulative_effect.lower < 150.0
    assert result.cumulative_effect.upper > 150.0

    # Relative effect: 150/300 = 0.5
    assert_in_delta(result.relative_effect.mean, 0.5, 0.1)
  end

  test "estimate_from_filter with no effect returns near-zero lift" do
    # Flat series with no treatment effect
    obs = List.duplicate(10.0, 100)
    on_air = Enum.to_list(50..79)

    result =
      CausalImpact.estimate_from_filter(obs, on_air,
        q: 1.0e-3,
        r: 1.0e-3,
        x0: 10.0,
        p0: 1.0
      )

    # No effect: cumulative should be near zero
    assert_in_delta(result.cumulative_effect.mean, 0.0, 1.0)
  end

  test "estimate_from_filter accepts Nx tensor input" do
    obs = Nx.tensor(Enum.map(0..49, fn _ -> 10.0 end), type: {:f, 32})
    on_air = Enum.to_list(20..29)

    result = CausalImpact.estimate_from_filter(obs, on_air, q: 0.1, r: 0.5, x0: 10.0, p0: 1.0)

    assert is_map(result)
    assert length(result.actual) == 10
  end

  test "estimate_from_filter preserves f64 precision for list input" do
    high_precision = 16_777_217.0
    obs = List.duplicate(high_precision, 12)

    result =
      CausalImpact.estimate_from_filter(obs, [8],
        q: 1.0e-9,
        r: 1.0e-6,
        x0: high_precision,
        p0: 1.0e-6
      )

    assert result.actual == [high_precision]
  end

  test "estimate_from_filter point effects have correct structure" do
    obs = Enum.map(0..49, fn idx -> if idx >= 30, do: 12.0, else: 10.0 end)
    on_air = Enum.to_list(30..49)

    result =
      CausalImpact.estimate_from_filter(obs, on_air,
        q: 1.0e-3,
        r: 1.0e-3,
        x0: 10.0,
        p0: 1.0
      )

    assert is_list(result.point_effects.mean)
    assert is_list(result.point_effects.lower)
    assert is_list(result.point_effects.upper)
    assert length(result.point_effects.mean) == 20

    # Each lower should be < mean < upper (for non-zero effects)
    Enum.zip([result.point_effects.lower, result.point_effects.mean, result.point_effects.upper])
    |> Enum.each(fn {l, m, u} ->
      assert l <= m, "lower (#{l}) should be <= mean (#{m})"
      assert m <= u, "mean (#{m}) should be <= upper (#{u})"
    end)
  end

  test "estimate_from_filter sorts and deduplicates valid intervention indices" do
    obs = Enum.map(0..9, &(&1 * 1.0))
    on_air = [3, 1, 3, 2]

    result =
      CausalImpact.estimate_from_filter(obs, on_air,
        q: 1.0e-3,
        r: 1.0e-3,
        x0: 10.0,
        p0: 1.0
      )

    assert result.actual == [1.0, 2.0, 3.0]
    assert length(result.baseline) == 3
    assert length(result.point_effects.mean) == 3
  end

  test "estimate_from_filter rejects invalid non-empty intervention indices" do
    obs = Enum.map(0..9, &(&1 * 1.0))

    invalid_index_lists = [
      [-1, 2],
      [2, 10],
      [2, 2.5]
    ]

    Enum.each(invalid_index_lists, fn on_air ->
      assert_raise ArgumentError, ~r/intervention_indices/, fn ->
        CausalImpact.estimate_from_filter(obs, on_air,
          q: 1.0e-3,
          r: 1.0e-3,
          x0: 10.0,
          p0: 1.0
        )
      end
    end)
  end

  test "estimate_from_filter empty intervention result keeps covariance metadata" do
    result =
      CausalImpact.estimate_from_filter(List.duplicate(10.0, 12), [],
        q: 1.0e-3,
        r: 0.25,
        x0: 10.0,
        p0: 1.0
      )

    assert result.cumulative_effect.cross_cov_included == false
    assert result.obs_variance == 0.25
  end

  test "estimate_from_filter cumulative variance includes observation noise" do
    obs = List.duplicate(10.0, 20)
    on_air = Enum.to_list(10..14)

    result =
      CausalImpact.estimate_from_filter(obs, on_air,
        q: 0.0,
        r: 1.0e-3,
        x0: 10.0,
        p0: 0.0
      )

    assert_in_delta result.cumulative_effect.mean, 0.0, 1.0e-10
    assert_in_delta result.cumulative_effect.sd, :math.sqrt(5.0e-3), 1.0e-10
  end

  if @emlx_backend? do
    @tag skip:
           "EMLX backend does not implement Nx.Backend.lu/3 required by structured filter smoothing"
  end

  test "estimate_structured_from_filter returns structured summary fields" do
    observations = TestHelpers.uplift_series(60, Enum.to_list(40..49), 20.0, 4.0)
    intervention_indices = Enum.to_list(40..49)
    spec = Components.local_level_spec(initial_state: 20.0, initial_cov: 1.0, process_var: 0.1)

    result =
      CausalImpact.estimate_structured_from_filter(observations, intervention_indices, spec,
        alpha: 0.05
      )

    assert is_map(result.point_effects)
    assert length(result.actual) == 10
    assert length(result.baseline) == 10
    assert result.cumulative_effect.cross_cov_included == true
    assert length(result.baseline_variance) == 10
    assert is_float(result.obs_variance)
  end

  test "estimate_structured_from_filter empty intervention result keeps covariance metadata" do
    spec = Components.local_level_spec(initial_state: 10.0, initial_cov: 1.0)

    result = CausalImpact.estimate_structured_from_filter(List.duplicate(10.0, 12), [], spec)

    assert result.cumulative_effect.cross_cov_included == false
  end

  if @emlx_backend? do
    @tag skip:
           "EMLX backend does not implement Nx.Backend.lu/3 required by structured filter smoothing"
  end

  test "estimate_structured_from_filter uses ModelSpec initial state and covariance" do
    observations = List.duplicate(50.0, 12)
    intervention_indices = Enum.to_list(8..11)

    anchored_spec =
      Components.local_level_spec(
        initial_state: 50.0,
        initial_cov: 1.0e-6,
        process_var: 1.0e-9,
        obs_var: 1.0e-6
      )

    diffuse_wrong_spec =
      Components.local_level_spec(
        initial_state: 0.0,
        initial_cov: 1.0e-6,
        process_var: 1.0e-9,
        obs_var: 1.0e-6
      )

    anchored =
      CausalImpact.estimate_structured_from_filter(
        observations,
        intervention_indices,
        anchored_spec
      )

    diffuse_wrong =
      CausalImpact.estimate_structured_from_filter(
        observations,
        intervention_indices,
        diffuse_wrong_spec
      )

    assert abs(Enum.at(anchored.baseline, 0) - 50.0) < 1.0
    assert abs(Enum.at(diffuse_wrong.baseline, 0) - 50.0) > 5.0
  end

  if @emlx_backend? do
    @tag skip:
           "EMLX backend does not implement Nx.Backend.lu/3 required by structured filter smoothing"
  end

  test "estimate_structured_from_filter respects ModelSpec fixed variances" do
    observations = List.duplicate(50.0, 20)
    intervention_indices = Enum.to_list(12..19)

    low_variance_spec =
      Components.local_level_spec(
        initial_state: 50.0,
        initial_cov: 1.0,
        process_var: 1.0e-9,
        obs_var: 1.0e-6
      )

    high_variance_spec =
      Components.local_level_spec(
        initial_state: 50.0,
        initial_cov: 1.0,
        process_var: 10.0,
        obs_var: 25.0
      )

    low =
      CausalImpact.estimate_structured_from_filter(
        observations,
        intervention_indices,
        low_variance_spec
      )

    high =
      CausalImpact.estimate_structured_from_filter(
        observations,
        intervention_indices,
        high_variance_spec
      )

    assert_in_delta low.obs_variance, 1.0e-6, 1.0e-12
    assert_in_delta high.obs_variance, 25.0, 1.0e-12
    assert high.cumulative_effect.sd > low.cumulative_effect.sd * 100.0
  end

  if @emlx_backend? do
    @tag skip:
           "EMLX backend does not implement Nx.Backend.lu/3 required by structured filter smoothing"
  end

  test "estimate_structured_from_filter uses q_spec initial variance instead of prior mean" do
    observations = List.duplicate(50.0, 20)
    intervention_indices = Enum.to_list(12..19)

    spec_with = fn process_var ->
      Components.local_level_spec(
        initial_state: 50.0,
        initial_cov: 1.0,
        process_var: process_var,
        obs_var: 0.01,
        prior_shape: 100.0,
        prior_scale: 100.0
      )
    end

    low_q =
      CausalImpact.estimate_structured_from_filter(
        observations,
        intervention_indices,
        spec_with.(1.0e-9)
      )

    high_q =
      CausalImpact.estimate_structured_from_filter(
        observations,
        intervention_indices,
        spec_with.(10.0)
      )

    assert_in_delta low_q.obs_variance, 0.01, 1.0e-12
    assert_in_delta high_q.obs_variance, 0.01, 1.0e-12
    assert high_q.cumulative_effect.sd > low_q.cumulative_effect.sd * 50.0
  end

  if @emlx_backend? do
    @tag skip:
           "EMLX backend does not implement Nx.Backend.lu/3 required by structured filter smoothing"
  end

  # Reference: condition the joint Gaussian of all states on the observed series
  # directly, with no filter, smoother or gain recursion involved.
  defp dense_cumulative_sd(f, q, r, p0, h_rows, indices) do
    t = length(h_rows)
    f64 = &Nx.as_type(&1, {:f, 64})
    [f, q, p0] = Enum.map([f, q, p0], f64)

    # covs[{i, j}] = Cov(x_i, x_j) under the prior, for i <= j
    {marginals, _} =
      Enum.map_reduce(1..t, p0, fn _, p ->
        p = f |> Nx.dot(p) |> Nx.dot(Nx.transpose(f)) |> Nx.add(q)
        {p, p}
      end)

    observed =
      for {p, i} <- Enum.with_index(marginals), into: %{} do
        {row, _} =
          Enum.map_reduce(i..(t - 1), p, fn j, cov ->
            projected =
              Enum.at(h_rows, i) |> Nx.dot(cov) |> Nx.dot(Enum.at(h_rows, j)) |> Nx.to_number()

            {{j, projected}, Nx.dot(cov, Nx.transpose(f))}
          end)

        {i, Map.new(row)}
      end

    cov = fn rows, cols ->
      Nx.tensor(for(i <- rows, do: for(j <- cols, do: observed[min(i, j)][max(i, j)])),
        type: {:f, 64}
      )
    end

    kept = Enum.to_list(0..(t - 1)) -- indices
    noise = Nx.multiply(Nx.eye(length(kept), type: {:f, 64}), r)
    cross = cov.(kept, indices)

    posterior =
      Nx.subtract(
        cov.(indices, indices),
        Nx.dot(Nx.transpose(cross), Nx.LinAlg.solve(Nx.add(cov.(kept, kept), noise), cross))
      )

    :math.sqrt(Nx.to_number(Nx.sum(posterior)) + length(indices) * r)
  end

  for indices <- [[5], [5, 6], [6, 7, 8, 9], [2, 3, 7, 10], [0, 11]] do
    test "cumulative sd matches dense Gaussian conditioning at #{inspect(indices)}" do
      indices = unquote(indices)
      obs = for i <- 0..11, do: 2.0 * :math.sin(i) + 0.1 * i
      h = for i <- 0..11, do: 1.0 + 0.3 * :math.cos(i)

      scalar =
        CausalImpact.estimate_from_filter(obs, indices,
          f: 0.8,
          h: Nx.tensor(h, type: {:f, 64}),
          q: 0.5,
          r: 1.0,
          x0: 0.0,
          p0: 4.0
        )

      assert_in_delta scalar.cumulative_effect.sd,
                      dense_cumulative_sd(
                        Nx.tensor([[0.8]], type: {:f, 64}),
                        Nx.tensor([[0.5]]),
                        1.0,
                        Nx.tensor([[4.0]]),
                        Enum.map(h, &Nx.tensor([&1], type: {:f, 64})),
                        indices
                      ),
                      1.0e-6

      spec =
        Components.local_linear_trend_spec(
          initial_level: 0.0,
          initial_cov_level: 4.0,
          initial_cov_slope: 0.5,
          var_level: 0.5,
          var_slope: 0.1,
          obs_var: 1.0
        )

      rows = Enum.map(h, &Nx.tensor([[&1, 0.2]], type: {:f, 64}))

      structured =
        CausalImpact.estimate_structured_from_filter(obs, indices, %{spec | h: rows}, [])

      assert_in_delta structured.cumulative_effect.sd,
                      dense_cumulative_sd(
                        spec.f,
                        Nx.tensor([[0.5, 0.0], [0.0, 0.1]], type: {:f, 64}),
                        1.0,
                        spec.p0,
                        Enum.map(rows, &Nx.squeeze(&1, axes: [0])),
                        indices
                      ),
                      1.0e-5
    end
  end

  test "estimate_structured_from_filter cumulative sd includes smoother cross covariance" do
    observations = List.duplicate(10.0, 20)
    intervention_indices = Enum.to_list(10..14)

    spec =
      Components.local_level_spec(
        initial_state: 10.0,
        initial_cov: 10.0,
        process_var: 1.0e-6,
        obs_var: 1.0e-6
      )

    result =
      CausalImpact.estimate_structured_from_filter(
        observations,
        intervention_indices,
        spec
      )

    diagonal_only_sd =
      result.baseline_variance
      |> Enum.map(&(&1 + result.obs_variance))
      |> Enum.sum()
      |> :math.sqrt()

    assert result.cumulative_effect.cross_cov_included == true
    assert result.cumulative_effect.sd > diagonal_only_sd * 1.2
  end

  if @emlx_backend? do
    @tag skip:
           "EMLX backend does not implement Nx.Backend.lu/3 required by structured filter smoothing"
  end

  test "estimate_structured_from_filter sorts and deduplicates valid intervention indices" do
    observations = Enum.map(1..8, &(&1 * 1.0))
    intervention_indices = [6, 3, 3]

    spec =
      Components.local_level_spec(
        initial_state: 1.0,
        initial_cov: 1.0,
        process_var: 0.1,
        obs_var: 0.1
      )

    result =
      CausalImpact.estimate_structured_from_filter(
        observations,
        intervention_indices,
        spec
      )

    assert result.actual == [4.0, 7.0]
    assert length(result.baseline) == 2
    assert length(result.point_effects.mean) == 2
  end

  test "estimate_structured_from_filter rejects invalid non-empty intervention indices" do
    observations = Enum.map(1..8, &(&1 * 1.0))

    spec =
      Components.local_level_spec(
        initial_state: 1.0,
        initial_cov: 1.0,
        process_var: 0.1,
        obs_var: 0.1
      )

    invalid_index_lists = [
      [-1, 3],
      [3, 8],
      [3, 3.5]
    ]

    Enum.each(invalid_index_lists, fn intervention_indices ->
      assert_raise ArgumentError, ~r/intervention_indices/, fn ->
        CausalImpact.estimate_structured_from_filter(
          observations,
          intervention_indices,
          spec
        )
      end
    end)
  end

  if @emlx_backend? do
    @tag skip:
           "EMLX backend does not implement Nx.Backend.lu/3 required by structured filter smoothing"
  end

  test "estimate_structured_from_filter accepts rank-1 static H tensors" do
    observations = TestHelpers.uplift_series(50, Enum.to_list(35..44), 15.0, 3.0)
    intervention_indices = Enum.to_list(35..44)

    spec =
      Components.local_linear_trend_spec(
        initial_level: 15.0,
        initial_slope: 0.0,
        initial_cov_level: 1.0,
        initial_cov_slope: 1.0,
        var_level: 0.1,
        var_slope: 0.01
      )
      |> Map.put(:h, Nx.tensor([1.0, 0.0]))

    result =
      CausalImpact.estimate_structured_from_filter(observations, intervention_indices, spec)

    assert length(result.actual) == 10
    assert length(result.baseline) == 10
    assert length(result.point_effects.mean) == 10
  end

  if @emlx_backend? do
    @tag skip:
           "EMLX backend does not implement Nx.Backend.lu/3 required by structured filter smoothing"
  end

  test "estimate_structured_from_filter accepts rank-2 time-varying H tensors" do
    observations = Enum.map(1..8, &(&1 * 1.0))
    intervention_indices = [5, 6]

    spec =
      Components.local_linear_trend_spec(
        initial_level: 1.0,
        initial_slope: 1.0,
        initial_cov_level: 1.0,
        initial_cov_slope: 1.0,
        var_level: 0.1,
        var_slope: 0.01
      )
      |> Map.put(:h, Nx.tensor(Enum.map(1..8, fn i -> [1.0, i / 10] end), type: {:f, 64}))

    result =
      CausalImpact.estimate_structured_from_filter(observations, intervention_indices, spec)

    assert length(result.actual) == 2
    assert length(result.baseline) == 2
    assert length(result.point_effects.mean) == 2
  end

  if @emlx_backend? do
    @tag skip:
           "EMLX backend does not implement Nx.Backend.lu/3 required by structured filter smoothing"
  end

  test "estimate_structured_from_filter accepts explicit observation schedules" do
    observations = Enum.map(1..8, &(&1 * 1.0))
    intervention_indices = [5, 6]

    base_spec =
      Components.local_linear_trend_spec(
        initial_level: 1.0,
        initial_slope: 1.0,
        initial_cov_level: 1.0,
        initial_cov_slope: 1.0,
        var_level: 0.1,
        var_slope: 0.01
      )

    static_spec =
      Map.put(base_spec, :h, ObservationSchedule.static(Nx.tensor([[1.0, 0.0]])))

    varying_spec =
      Map.put(
        base_spec,
        :h,
        ObservationSchedule.time_varying(
          Nx.tensor(Enum.map(1..8, fn i -> [1.0, i / 10] end), type: {:f, 64})
        )
      )

    Enum.each([static_spec, varying_spec], fn spec ->
      result =
        CausalImpact.estimate_structured_from_filter(observations, intervention_indices, spec)

      assert length(result.actual) == 2
      assert length(result.baseline) == 2
      assert length(result.point_effects.mean) == 2
    end)
  end
end
