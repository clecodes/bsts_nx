defmodule BstsNx.DiminishingShapleyTest do
  use ExUnit.Case, async: true

  alias BstsNx.{ShapleyAllocator, SpotAttributor}

  doctest BstsNx.ShapleyAllocator, only: [diminishing_shapley: 2]

  defp players(lifts) do
    for {lift, i} <- Enum.with_index(lifts), into: %{}, do: {"s#{i}", lift}
  end

  defp spots(lifts), do: for(id <- Map.keys(lifts), do: %{id: id, window_start: 0, window_end: 1})

  defp enumerate(lifts, decay) do
    value_fn = ShapleyAllocator.default_value_function(lifts, decay: decay)
    ShapleyAllocator.exact_shapley(spots(lifts), value_fn)
  end

  defp assert_same(actual, expected, tolerance) do
    assert Map.keys(actual) == Map.keys(expected)
    for {id, value} <- expected, do: assert_in_delta(actual[id], value, tolerance)
  end

  # Mixed signs, zeros, exact duplicates and opposite-sign ties, by size.
  defp random_lifts(n) do
    Enum.map(1..n, fn _ ->
      Enum.random([0.0, 5.0, -5.0, 12.5]) + Enum.random([0, 0, 1]) * :rand.normal()
    end)
  end

  for decay <- [0.0, 0.3, 0.7, 1.0, 1.2] do
    test "matches coalition enumeration at decay #{decay}" do
      :rand.seed(:exsss, {1, 2, 3})

      for n <- 1..9, _ <- 1..4 do
        lifts = n |> random_lifts() |> players()

        assert_same(
          ShapleyAllocator.diminishing_shapley(lifts, decay: unquote(decay)),
          enumerate(lifts, unquote(decay)),
          1.0e-9
        )
      end
    end
  end

  test "handles whole-group ties and the empty game" do
    assert ShapleyAllocator.diminishing_shapley(%{}) == %{}

    for lifts <- [List.duplicate(7.0, 6), [7.0, -7.0, 7.0, -7.0], List.duplicate(0.0, 5)] do
      lifts = players(lifts)
      assert_same(ShapleyAllocator.diminishing_shapley(lifts), enumerate(lifts, 0.7), 1.0e-9)
    end
  end

  test "enumeration still chains near-ties from neighbour to neighbour" do
    lifts = %{"a" => 1.0, "b" => -0.99999999999925, "c" => 0.9999999999985}
    value_fn = ShapleyAllocator.default_value_function(lifts, decay: 0.5)
    average_weight = (1.0 + 0.5 + 0.25) / 3
    assert_in_delta value_fn.(["a", "b", "c"]), average_weight, 1.0e-9
  end

  test "agrees with Monte Carlo and stays efficient above the enumeration limit" do
    lifts = players(for i <- 1..16, do: 100.0 / i)
    value_fn = ShapleyAllocator.default_value_function(lifts)
    exact = ShapleyAllocator.diminishing_shapley(lifts)

    sampled =
      ShapleyAllocator.monte_carlo_shapley(spots(lifts), value_fn, 4_000, Nx.Random.key(3))

    assert_in_delta exact |> Map.values() |> Enum.sum(),
                    value_fn.(Enum.sort(Map.keys(lifts))),
                    1.0e-9

    assert_same(exact, sampled, 1.0)
  end

  test "attribution of a crowded group is exact, so the sampling options do not change it" do
    n = 20
    spots = for i <- 1..n, do: %{id: "s#{i}", window_start: i, window_end: i + 25}
    observations = for t <- 0..60, do: 100.0 + 10.0 * :math.sin(t / 5)

    baseline = %{
      mean: List.duplicate(95.0, 61),
      variance: List.duplicate(1.0, 61),
      obs_variance: 0.5
    }

    default = SpotAttributor.attribute(observations, spots, baseline)

    assert default ==
             SpotAttributor.attribute(observations, spots, baseline,
               n_samples: 50,
               key: Nx.Random.key(9)
             )

    allocated = default.attributions |> Enum.map(& &1.lift) |> Enum.sum()
    assert_in_delta allocated, default.total_lift, 1.0e-8
  end
end
