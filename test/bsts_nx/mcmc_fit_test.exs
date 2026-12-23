defmodule BstsNx.McmcFitTest do
  use ExUnit.Case, async: true

  alias BstsNx.McmcFit
  alias BstsNx.{Components, GibbsSampler, ModelSpec}

  test "normalizes observations and auto-selects the scalar sampler" do
    fit =
      McmcFit.run([1, Nx.tensor(2.0), 3.5], :auto,
        num_samples: 1,
        burn_in: 0,
        seed: 42,
        fused: false
      )

    assert %McmcFit{} = fit
    assert fit.observations == [1.0, 2.0, 3.5]
    assert fit.method == :scalar
    assert fit.spec == nil
    assert length(fit.posterior_samples) == 1
  end

  test "normalizes rank-one tensor observations" do
    fit =
      McmcFit.run(Nx.tensor([1.0, 2.0, 3.0], type: {:f, 64}), :scalar,
        num_samples: 1,
        burn_in: 0,
        seed: 42,
        fused: false
      )

    assert fit.observations == [1.0, 2.0, 3.0]
  end

  test "auto-selects a structured model when model-building options require one" do
    fit =
      McmcFit.run([1.0, 2.0, 3.0, 4.0], :auto,
        seasonality: 2,
        num_samples: 1,
        burn_in: 0,
        seed: 42,
        fused: false
      )

    assert fit.method == :structured
    assert %ModelSpec{} = fit.spec
    assert [%{q_matrix: %Nx.Tensor{}, states: states}] = fit.posterior_samples
    assert length(states) == 4
  end

  test "retains an explicit structured model specification" do
    spec = Components.local_level_spec(initial_state: 10.0)

    fit =
      McmcFit.run([10.0, 11.0, 12.0], spec,
        num_samples: 1,
        burn_in: 0,
        seed: 42,
        fused: false
      )

    assert fit.method == :structured
    assert fit.spec == spec
    assert length(fit.posterior_samples) == 1
  end

  test "validates an explicit model before downstream sampler controls" do
    invalid_spec = %{Components.local_level_spec() | obs_var: -1.0}

    assert_raise ArgumentError, ~r/obs_var must be > 0/, fn ->
      McmcFit.run([1.0, 2.0], invalid_spec,
        num_samples: 1,
        burn_in: -1,
        seed: 42
      )
    end
  end

  test "rejects empty observations and invalid iteration controls" do
    assert_raise ArgumentError, ~r/observations must be non-empty/, fn ->
      McmcFit.run([], :scalar)
    end

    for opts <- [
          [num_samples: 0],
          [num_samples: 1.5],
          [num_samples: 1, burn_in: -1],
          [num_samples: 1, thin: 0]
        ] do
      assert_raise ArgumentError, fn ->
        McmcFit.run([1.0, 2.0], :scalar, opts)
      end
    end
  end

  test "defaults burn-in to half the requested sample count" do
    common = [num_samples: 2, seed: 42, fused: false]

    default = McmcFit.run([1.0, 2.0, 3.0], :scalar, common)

    # The sampler itself is the reference, so a dropped :burn_in is caught.
    explicit =
      GibbsSampler.sample([1.0, 2.0, 3.0], 2, 1.0, 1.0, 1.0, 1.0,
        burn_in: 1,
        seed: 42,
        fused: false
      )

    assert normalize_tensors(default.posterior_samples) ==
             normalize_tensors(explicit)
  end

  # Deep-maps any %Nx.Tensor{} found in the given term to a plain Elixir
  # value (a number for scalars, a flat list otherwise), so structural `==`
  # comparisons are exact regardless of which backend/device buffer backs
  # equal-valued tensors (e.g. BinaryBackend vs. EXLA.Backend).
  defp normalize_tensors(%Nx.Tensor{} = tensor) do
    if Nx.rank(tensor) == 0 do
      Nx.to_number(tensor)
    else
      Nx.to_flat_list(tensor)
    end
  end

  defp normalize_tensors(%_struct{} = other), do: other

  defp normalize_tensors(map) when is_map(map),
    do: Map.new(map, fn {k, v} -> {k, normalize_tensors(v)} end)

  defp normalize_tensors(list) when is_list(list), do: Enum.map(list, &normalize_tensors/1)
  defp normalize_tensors(other), do: other

  test "forwards scalar initialization and prior options" do
    assert_raise ArgumentError, ~r/prior_shape must be a positive number/, fn ->
      McmcFit.run([1.0, 2.0, 3.0], :scalar,
        num_samples: 1,
        burn_in: 0,
        prior_shape: 0,
        fused: false
      )
    end

    fit =
      McmcFit.run([nil, 2.0, 3.0], :scalar,
        num_samples: 1,
        burn_in: 0,
        seed: 42,
        fused: false
      )

    assert Enum.all?(hd(fit.posterior_samples).states, fn state ->
             state |> Nx.to_number() |> is_number()
           end)
  end
end
