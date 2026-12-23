defmodule BstsNx.KalmanFilterDefnScalarMultiAgreementTest do
  use ExUnit.Case, async: true

  alias BstsNx.KalmanFilter

  # Squeeze multi outputs ({t,1} and {t,1,1}) down to scalar shape {t}.
  defp to_scalar({xs, ps}) do
    {Nx.squeeze(xs, axes: [1]), Nx.squeeze(ps, axes: [1, 2])}
  end

  test "filter_defn and filter_defn_multi(n=1) agree on a clean series" do
    obs = Nx.tensor([1.0, 2.0, 1.5, 3.0, 2.5, 4.0], type: {:f, 64})

    {xs_s, ps_s} = KalmanFilter.filter_defn(obs, 1.0, 1.0, 0.1, 0.5, 0.0, 1.0)

    {xs_m, ps_m} =
      KalmanFilter.filter_defn_multi(
        obs,
        Nx.tensor([[1.0]]),
        Nx.tensor([[1.0]]),
        Nx.tensor([[0.1]]),
        0.5,
        Nx.tensor([0.0]),
        Nx.tensor([[1.0]])
      )
      |> to_scalar()

    assert Nx.all_close(xs_s, xs_m, atol: 1.0e-6, rtol: 1.0e-6) |> Nx.to_number() == 1
    assert Nx.all_close(ps_s, ps_m, atol: 1.0e-6, rtol: 1.0e-6) |> Nx.to_number() == 1
  end

  test "filter_defn and filter_defn_multi(n=1) agree across a missing observation" do
    nan = Nx.Constants.nan() |> Nx.to_number()
    obs = Nx.tensor([1.0, 2.0, nan, 3.0, 2.5], type: {:f, 64})

    {xs_s, ps_s} = KalmanFilter.filter_defn(obs, 1.0, 1.0, 0.2, 0.4, 0.0, 1.0)

    {xs_m, ps_m} =
      KalmanFilter.filter_defn_multi(
        obs,
        Nx.tensor([[1.0]]),
        Nx.tensor([[1.0]]),
        Nx.tensor([[0.2]]),
        0.4,
        Nx.tensor([0.0]),
        Nx.tensor([[1.0]])
      )
      |> to_scalar()

    assert Nx.all_close(xs_s, xs_m, atol: 1.0e-6, rtol: 1.0e-6) |> Nx.to_number() == 1
    assert Nx.all_close(ps_s, ps_m, atol: 1.0e-6, rtol: 1.0e-6) |> Nx.to_number() == 1
  end
end
