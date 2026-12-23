defmodule BstsNx.KalmanFilterHNormalizationTest do
  use ExUnit.Case, async: true

  alias BstsNx.KalmanFilter
  alias BstsNx.ObservationSchedule

  test "explicit observation schedules match legacy eager filter encodings" do
    observations = [1.0, 1.4, 1.1, 1.8]
    f = Nx.tensor([[1.0, 1.0], [0.0, 1.0]])
    q = Nx.tensor([[0.1, 0.0], [0.0, 0.02]])
    x0 = Nx.tensor([0.0, 0.0])
    p0 = Nx.eye(2)

    static_h = Nx.tensor([[1.0, 0.0]], type: {:f, 32})

    assert_filter_series_close(
      KalmanFilter.filter_with_pred(observations, f, static_h, q, 0.5, x0, p0),
      KalmanFilter.filter_with_pred(
        observations,
        f,
        ObservationSchedule.static(static_h),
        q,
        0.5,
        x0,
        p0
      )
    )

    varying_h = Nx.tensor([[1.0, 0.0], [1.0, 0.2], [1.0, -0.1], [1.0, 0.3]])

    assert_filter_series_close(
      KalmanFilter.filter_with_pred(observations, f, varying_h, q, 0.5, x0, p0),
      KalmanFilter.filter_with_pred(
        observations,
        f,
        ObservationSchedule.time_varying(varying_h),
        q,
        0.5,
        x0,
        p0
      )
    )
  end

  test "compiled scalar filter accepts explicit static and time-varying schedules" do
    observations = Nx.tensor([1.0, 1.4, 1.1, 1.8])
    varying_h = Nx.tensor([1.0, 0.9, 1.1, 1.0])

    assert_defn_series_close(
      KalmanFilter.filter_defn(observations, 1.0, 1.0, 0.1, 0.5, 0.0, 1.0),
      KalmanFilter.filter_defn(
        observations,
        1.0,
        ObservationSchedule.static(Nx.tensor(1.0)),
        0.1,
        0.5,
        0.0,
        1.0
      )
    )

    assert_defn_series_close(
      KalmanFilter.filter_defn(observations, 1.0, varying_h, 0.1, 0.5, 0.0, 1.0),
      KalmanFilter.filter_defn(
        observations,
        1.0,
        ObservationSchedule.time_varying(varying_h),
        0.1,
        0.5,
        0.0,
        1.0
      )
    )
  end

  test "time-varying tensor H encodings match equivalent list encodings" do
    assert_filter_series_close(
      KalmanFilter.filter_with_pred(
        [1.0, 1.4, 1.1, 1.8],
        1.0,
        Nx.tensor([1.0, 0.9, 1.1, 1.0], type: {:f, 32}),
        0.1,
        0.5,
        0.0,
        1.0
      ),
      KalmanFilter.filter_with_pred(
        [1.0, 1.4, 1.1, 1.8],
        1.0,
        [1.0, 0.9, 1.1, 1.0],
        0.1,
        0.5,
        0.0,
        1.0
      )
    )

    row_h = [[1.0, 0.0], [1.0, 0.2], [1.0, -0.1], [1.0, 0.3]]

    assert_filter_series_close(
      KalmanFilter.filter_with_pred(
        [1.0, 1.4, 1.1, 1.8],
        Nx.tensor([[1.0, 1.0], [0.0, 1.0]]),
        Nx.tensor(row_h, type: {:f, 32}),
        Nx.tensor([[0.1, 0.0], [0.0, 0.02]]),
        0.5,
        Nx.tensor([0.0, 0.0]),
        Nx.eye(2)
      ),
      KalmanFilter.filter_with_pred(
        [1.0, 1.4, 1.1, 1.8],
        Nx.tensor([[1.0, 1.0], [0.0, 1.0]]),
        Enum.map(row_h, &Nx.tensor(&1, type: {:f, 32})),
        Nx.tensor([[0.1, 0.0], [0.0, 0.02]]),
        0.5,
        Nx.tensor([0.0, 0.0]),
        Nx.eye(2)
      )
    )

    matrix_h = [
      [[1.0, 0.0], [0.0, 1.0]],
      [[1.0, 0.1], [0.0, 1.0]],
      [[1.0, -0.1], [0.2, 1.0]]
    ]

    assert_filter_series_close(
      KalmanFilter.filter_with_pred(
        [Nx.tensor([1.0, 0.5]), Nx.tensor([1.2, 0.6]), Nx.tensor([1.1, 0.4])],
        Nx.eye(2),
        Nx.tensor(matrix_h, type: {:f, 32}),
        Nx.multiply(Nx.eye(2), 0.1),
        Nx.multiply(Nx.eye(2), 0.2),
        Nx.tensor([0.0, 0.0]),
        Nx.eye(2)
      ),
      KalmanFilter.filter_with_pred(
        [Nx.tensor([1.0, 0.5]), Nx.tensor([1.2, 0.6]), Nx.tensor([1.1, 0.4])],
        Nx.eye(2),
        Enum.map(matrix_h, &Nx.tensor(&1, type: {:f, 32})),
        Nx.multiply(Nx.eye(2), 0.1),
        Nx.multiply(Nx.eye(2), 0.2),
        Nx.tensor([0.0, 0.0]),
        Nx.eye(2)
      )
    )
  end

  defp assert_filter_series_close({filtered_a, predicted_a}, {filtered_b, predicted_b}) do
    assert length(filtered_a) == length(filtered_b)
    assert length(predicted_a) == length(predicted_b)

    assert_state_pairs_close(filtered_a, filtered_b)
    assert_state_pairs_close(predicted_a, predicted_b)
  end

  defp assert_state_pairs_close(left, right) do
    Enum.zip(left, right)
    |> Enum.each(fn {{x_a, p_a}, {x_b, p_b}} ->
      assert_tensor_close(x_a, x_b)
      assert_tensor_close(p_a, p_b)
    end)
  end

  defp assert_tensor_close(left, right) do
    assert Nx.shape(left) == Nx.shape(right)
    assert Nx.all_close(left, right, atol: 1.0e-8, rtol: 1.0e-8) |> Nx.to_number() == 1
  end

  defp assert_defn_series_close({states_a, covariances_a}, {states_b, covariances_b}) do
    assert_tensor_close(states_a, states_b)
    assert_tensor_close(covariances_a, covariances_b)
  end
end
