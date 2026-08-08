defmodule BstsNx.Imputer do
  @moduledoc false
  # PROTOTYPE (plan 014 spike). Scalar local-level imputation over the existing
  # compiled filter + RTS smoother. Not public API — pending design review.

  alias BstsNx.{KalmanFilter, Smoother}

  @doc false
  # observations: list of numbers with `nil` for gaps.
  # Returns a list of maps, one per input index:
  #   %{index:, observed: number | nil, imputed: float, std: float, missing?: boolean}
  def impute(observations, opts \\ []) when is_list(observations) do
    f = Keyword.get(opts, :f, 1.0)
    h = Keyword.get(opts, :h, 1.0)
    q = Keyword.get(opts, :q, 1.0)
    r = Keyword.get(opts, :r, 1.0)
    x0 = Keyword.get(opts, :x0, first_finite(observations))
    p0 = Keyword.get(opts, :p0, 1.0)

    nan = Nx.Constants.nan() |> Nx.to_number()
    masked = Enum.map(observations, fn v -> if is_nil(v), do: nan, else: v * 1.0 end)
    obs_t = Nx.tensor(masked, type: {:f, 64})

    {xs, ps} = KalmanFilter.filter_defn(obs_t, f, h, q, r, x0, p0)
    {sxs, sps} = Smoother.rts_defn(xs, ps, f, q)

    imputed = sxs |> Nx.multiply(h) |> Nx.to_flat_list()
    # observation-space std at each step: sqrt(h^2 * P^s + r)
    stds =
      sps
      |> Nx.multiply(h * h)
      |> Nx.add(r)
      |> Nx.max(0.0)
      |> Nx.sqrt()
      |> Nx.to_flat_list()

    observations
    |> Enum.with_index()
    |> Enum.map(fn {v, i} ->
      %{
        index: i,
        observed: v,
        imputed: Enum.at(imputed, i),
        std: Enum.at(stds, i),
        missing?: is_nil(v)
      }
    end)
  end

  defp first_finite(obs), do: Enum.find(obs, 0.0, &is_number/1) * 1.0
end
