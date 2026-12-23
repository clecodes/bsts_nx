defmodule BstsNx.ForecasterWeightedScheduleTest do
  use ExUnit.Case, async: true

  alias BstsNx.{Components, Forecaster, ObservationSchedule, ObservationWeights}

  test "prewhitens explicit schedules without reinterpreting static matrices" do
    static = ObservationSchedule.static(Nx.tensor([[2.0, 0.0]]))
    varying = ObservationSchedule.time_varying(Nx.tensor([[2.0, 1.0], [4.0, 3.0]]))

    assert static |> ObservationWeights.prewhiten_h([1.0, 4.0]) |> rows() ==
             [[2.0, 0.0], [1.0, 0.0]]

    assert varying |> ObservationWeights.prewhiten_h([1.0, 4.0]) |> rows() ==
             [[2.0, 1.0], [2.0, 1.5]]

    assert_raise ArgumentError, ~r/covers 2 steps, requested 3/, fn ->
      ObservationWeights.prewhiten_h(varying, [1.0, 1.0, 1.0])
    end

    # Two simultaneous observations are not two time steps, even when the
    # number of weights happens to equal the matrix's row count.
    assert_raise ArgumentError, ~r/observation row must have shape/, fn ->
      ObservationWeights.prewhiten_h(ObservationSchedule.static(Nx.eye(2)), [1.0, 4.0])
    end
  end

  test "weighted tensor observations fit explicit schedules and retain the response scale" do
    observations = Nx.tensor([10.0, 6.0, 13.0], type: {:f, 64})
    weights = Nx.tensor([1.0, 4.0, 1.0], type: {:f, 64})
    schedule = ObservationSchedule.time_varying(Nx.tensor([[1.0], [0.5], [1.0]]))
    spec = %{Components.local_level_spec(initial_state: 10.0) | h: schedule}

    fit =
      Forecaster.fit(observations,
        model_spec: spec,
        observation_variance_weights: weights,
        num_samples: 3,
        burn_in: 1,
        seed: 181
      )

    assert fit.training_length == 3
    assert fit.method == :structured
    assert fit.observation_variance_mode == :scaled_known
    assert fit.spec == spec

    decomposition = Forecaster.decompose(fit)
    [first, middle, last] = Enum.map(decomposition.states, &hd/1)
    assert_close(decomposition.fitted, [first, middle / 2.0, last])

    forecast = Forecaster.predict(fit, horizon: 2, return: :both, seed: 182)
    assert forecast.num_draws == 3
    assert Enum.all?(forecast.draws, &(length(&1) == 2))
  end

  test "weighted forecasts repeat the final scheduled row on the original response scale" do
    for h <- [
          ObservationSchedule.static(Nx.tensor([[0.5]], type: {:f, 64})),
          ObservationSchedule.time_varying(Nx.tensor([[1.0], [0.5]], type: {:f, 64})),
          Nx.tensor([[1.0], [0.5]], type: {:f, 64})
        ] do
      fit = deterministic_fit(h, [8.0], 0)

      forecast =
        Forecaster.predict(fit,
          horizon: 3,
          future_observation_variance_weights: [1.0, 4.0, 9.0],
          return: :both,
          seed: 183
        )

      assert_close(forecast.mean, [4.0, 4.0, 4.0])
      assert_close(hd(forecast.draws), [4.0, 4.0, 4.0])
    end
  end

  test "future regressors and weights compose with an explicit training schedule" do
    schedule =
      ObservationSchedule.time_varying(Nx.tensor([[1.0, 1.0], [1.0, 2.0]], type: {:f, 64}))

    fit = deterministic_fit(schedule, [10.0, 2.0], 1)

    forecast =
      Forecaster.predict(fit,
        horizon: 2,
        future_regressors: [[5.0], [8.0]],
        future_observation_variance_weights: [4.0, 9.0],
        return: :both,
        seed: 184
      )

    assert_close(forecast.mean, [20.0, 26.0])
    assert_close(hd(forecast.draws), [20.0, 26.0])
  end

  test "weighted fitting retains shared input validation and sampler controls" do
    cases = [
      {[], [num_samples: 0], ~r/non-empty/},
      {[:bad], [num_samples: 0], ~r/num_samples/},
      {[:bad], [num_samples: 1, burn_in: -1], ~r/observations must be numbers/},
      {Nx.tensor([[1.0]]), [num_samples: 1], ~r/rank-1 tensor/},
      {[1.0], [num_samples: 1, burn_in: -1], ~r/burn_in/},
      {[1.0], [num_samples: 1, thin: 0], ~r/thin/},
      {[1.0],
       [
         num_samples: 1,
         burn_in: -1,
         model_spec: %{Components.local_level_spec() | obs_var: -1.0}
       ], ~r/obs_var must be > 0/}
    ]

    for {observations, opts, message} <- cases do
      assert_raise ArgumentError, message, fn ->
        Forecaster.fit(observations, Keyword.put(opts, :observation_variance_weights, [1.0]))
      end
    end
  end

  defp deterministic_fit(h, state, n_regression_dims) do
    state_dim = length(state)
    spec = %{Components.local_level_spec() | f: Nx.eye(state_dim), h: h}

    %{
      method: :structured,
      posterior_samples: [
        %{
          states: [Nx.tensor(state, type: {:f, 64})],
          q_matrix: Nx.broadcast(0.0, {state_dim, state_dim}),
          obs_var: Nx.tensor(0.0)
        }
      ],
      spec: spec,
      training_length: 2,
      n_regression_dims: n_regression_dims,
      observation_variance_mode: :scaled_known
    }
  end

  defp rows(tensors), do: Enum.map(tensors, &Nx.to_flat_list/1)

  defp assert_close(actual, expected) do
    assert length(actual) == length(expected)

    Enum.zip(actual, expected)
    |> Enum.each(fn {actual_value, expected_value} ->
      assert_in_delta actual_value, expected_value, 1.0e-8
    end)
  end
end
