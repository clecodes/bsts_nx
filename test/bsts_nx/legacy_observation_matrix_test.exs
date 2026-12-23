defmodule BstsNx.LegacyObservationMatrixTest do
  # Observation-matrix forms accepted before `ObservationSchedule` existed.
  use ExUnit.Case, async: true

  alias BstsNx.{CausalImpact, Components, KalmanFilter, ObservationSchedule, Operational}

  defp f64(value), do: Nx.tensor(value, type: {:f, 64})
  defp state(value), do: f64([value, value])

  defp values(filtered), do: Enum.map(filtered, fn {x, _p} -> Nx.to_flat_list(x) end)

  describe "eager Kalman filter" do
    test "predicts through all-missing observations with a multivariate H" do
      eye = Nx.eye(2)

      for h <- [
            Nx.broadcast(1.0, {2, 2, 2}),
            [eye, eye],
            ObservationSchedule.static(eye)
          ] do
        {filtered, predicted} =
          KalmanFilter.filter_with_pred([nil, nil], eye, h, eye, eye, state(3.0), eye)

        assert values(filtered) == [[3.0, 3.0], [3.0, 3.0]]
        assert values(predicted) == values(filtered)
      end
    end

    test "still checks the observation dimension when a value is present" do
      eye = Nx.eye(2)

      assert_raise ArgumentError, ~r/observation dimension must be 1, got 2/, fn ->
        KalmanFilter.filter([1.0, nil], eye, [eye, eye], eye, 1.0, state(0.0), eye)
      end
    end

    test "a scalar H broadcasts over a multivariate observation" do
      eye = Nx.eye(2, type: {:f, 64})
      observations = [f64([1.0, 2.0]), f64([2.0, 3.0])]
      filter = &KalmanFilter.filter(observations, eye, &1, eye, eye, state(0.0), eye)

      for h <- [1.0, Nx.tensor(1.0)] do
        for {actual, expected} <- Enum.zip(values(filter.(h)), values(filter.(eye))),
            {a, e} <- Enum.zip(actual, expected) do
          assert_in_delta a, e, 1.0e-12
        end
      end
    end

    test "each legacy list entry keeps its own dtype" do
      # 2^24 + 1 is not representable in f32, so stacking the rows would round it.
      h = [Nx.tensor(16_777_217), Nx.tensor(1.0, type: {:f, 32})]
      observations = [f64(16_777_217.0), f64(1.0)]

      [{first, _} | _] =
        KalmanFilter.filter(observations, f64(1.0), h, f64(0.0), f64(1.0e-9), f64(0.0), f64(1.0))

      assert_in_delta Nx.to_number(first), 1.0, 1.0e-12
    end

    test "rejects an explicit schedule whose state dimension does not match" do
      schedule = ObservationSchedule.static(Nx.tensor([[1.0, 2.0]]))

      assert_raise ArgumentError, ~r/state dimension must be 1, got 2/, fn ->
        KalmanFilter.filter([1.0], 1.0, schedule, 1.0, 1.0, 0.0, 1.0)
      end
    end
  end

  test "composition accepts scalar-tensor rows for a one-state component" do
    varying = %{Components.local_level_spec() | h: [Nx.tensor(2.0), Nx.tensor(3.0)]}
    composed = Components.compose_specs(varying, Components.local_level_spec())

    assert Enum.map(composed.h, &Nx.to_flat_list/1) == [[2.0, 1.0], [3.0, 1.0]]
  end

  test "structured impact ignores rows between the pre and post periods" do
    row = Nx.tensor([[1.0]])
    gap = [Nx.tensor([[1.0]], names: [:a, :b]), Nx.tensor([[1.0]], names: [:c, :d])]
    spec = Components.local_level_spec(initial_state: 1.0)
    observations = Enum.map(1..6, &(&1 * 1.0))

    estimate = fn h ->
      CausalImpact.estimate_structured(observations, {1, 2}, {5, 6}, %{spec | h: h},
        num_samples: 2,
        burn_in: 0,
        seed: 1,
        fused: false
      ).counterfactual
    end

    assert estimate.([row, row] ++ gap ++ [row, row]) == estimate.(List.duplicate(row, 6))
  end

  test "operational preparation casts rows before stacking them" do
    h = [Nx.tensor([[16_777_217]]), Nx.tensor([[1.0]], type: {:f, 32})]
    prepared = Operational.prepare(%{Components.local_level_spec() | h: h}, {1, 1}, {2, 2})

    assert Nx.to_flat_list(prepared.pre_h) == [16_777_217.0]
  end

  test "zero steps give an empty list or a clear error" do
    static = ObservationSchedule.static(Nx.tensor([[1.0]]))
    varying = ObservationSchedule.time_varying(Nx.tensor([[1.0], [2.0]]))

    assert ObservationSchedule.matrices(static, 0) == []
    assert ObservationSchedule.slice(static, 0, 0) == static

    for call <- [
          fn -> ObservationSchedule.tensor(static, 0) end,
          fn -> ObservationSchedule.slice(varying, 2, 0) end,
          fn -> ObservationSchedule.repeat_last(varying, 0) end,
          fn -> ObservationSchedule.matrices(varying, 0) end
        ] do
      assert_raise ArgumentError, ~r/at least one step/, call
    end
  end
end
