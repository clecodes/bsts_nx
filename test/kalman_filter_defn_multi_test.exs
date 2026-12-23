defmodule BstsNx.KalmanFilterDefnMultiTest do
  use ExUnit.Case, async: true

  alias BstsNx.KalmanFilter
  alias BstsNx.ObservationSchedule

  test "filter_defn_multi matches eager filter_with_pred for scalar observations" do
    nan = Nx.Constants.nan() |> Nx.to_number()
    observations = [1.0, 1.4, nan, 2.1, 2.6]
    obs_t = Nx.tensor(observations, type: {:f, 32})

    f = Nx.tensor([[1.0, 1.0], [0.0, 1.0]])
    h = Nx.tensor([[1.0, 0.0]])
    q = Nx.tensor([[0.1, 0.0], [0.0, 0.02]])
    r = Nx.tensor(0.15)
    x0 = Nx.tensor([0.0, 0.0])
    p0 = Nx.eye(2)

    {filtered_eager, _pred} = KalmanFilter.filter_with_pred(observations, f, h, q, r, x0, p0)
    xs_eager = filtered_eager |> Enum.map(&elem(&1, 0)) |> Nx.stack()
    ps_eager = filtered_eager |> Enum.map(&elem(&1, 1)) |> Nx.stack()

    {xs_defn, ps_defn} = KalmanFilter.filter_defn_multi(obs_t, f, h, q, r, x0, p0)

    assert Nx.shape(xs_defn) == Nx.shape(xs_eager)
    assert Nx.shape(ps_defn) == Nx.shape(ps_eager)
    assert Nx.all_close(xs_defn, xs_eager, atol: 1.0e-4, rtol: 1.0e-4) |> Nx.to_number() == 1
    assert Nx.all_close(ps_defn, ps_eager, atol: 1.0e-4, rtol: 1.0e-4) |> Nx.to_number() == 1
  end

  test "filter_defn_multi accepts time-varying h rows" do
    observations = Nx.tensor([1.0, 2.0, 3.0], type: {:f, 32})
    f = Nx.eye(2)
    h_t = Nx.tensor([[1.0, 0.0], [1.0, 0.1], [1.0, 0.2]])
    q = Nx.tensor([[0.05, 0.0], [0.0, 0.01]])
    r = 0.2
    x0 = [0.0, 0.0]
    p0 = Nx.eye(2)

    {xs, ps} = KalmanFilter.filter_defn_multi(observations, f, h_t, q, r, x0, p0)

    assert Nx.shape(xs) == {3, 2}
    assert Nx.shape(ps) == {3, 2, 2}
  end

  test "filter_defn_multi accepts explicit static and time-varying schedules" do
    observations = Nx.tensor([1.0, 2.0, 3.0], type: {:f, 32})
    f = Nx.eye(2)
    static_h = Nx.tensor([[1.0, 0.0]])
    varying_h = Nx.tensor([[1.0, 0.0], [1.0, 0.1], [1.0, 0.2]])
    q = Nx.tensor([[0.05, 0.0], [0.0, 0.01]])
    p0 = Nx.eye(2)

    assert_filter_close(
      KalmanFilter.filter_defn_multi(observations, f, static_h, q, 0.2, [0.0, 0.0], p0),
      KalmanFilter.filter_defn_multi(
        observations,
        f,
        ObservationSchedule.static(static_h),
        q,
        0.2,
        [0.0, 0.0],
        p0
      )
    )

    assert_filter_close(
      KalmanFilter.filter_defn_multi(observations, f, varying_h, q, 0.2, [0.0, 0.0], p0),
      KalmanFilter.filter_defn_multi(
        observations,
        f,
        ObservationSchedule.time_varying(varying_h),
        q,
        0.2,
        [0.0, 0.0],
        p0
      )
    )
  end

  defp assert_filter_close({states_a, covariances_a}, {states_b, covariances_b}) do
    assert Nx.all_close(states_a, states_b, atol: 1.0e-8, rtol: 1.0e-8) |> Nx.to_number() == 1

    assert Nx.all_close(covariances_a, covariances_b, atol: 1.0e-8, rtol: 1.0e-8)
           |> Nx.to_number() == 1
  end
end
