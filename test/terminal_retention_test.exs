defmodule BstsNx.TerminalRetentionTest do
  use ExUnit.Case, async: true

  alias BstsNx.{Components, GibbsSampler}

  @observations [10.0, 10.4, nil, 11.1, 10.8, 11.6, 12.0, 11.7, 12.4, 12.9]
  @controls [burn_in: 2, thin: 2, seed: 11]

  defp assert_terminal_of(terminal, full) do
    assert length(terminal) == length(full)

    for {kept, all} <- Enum.zip(terminal, full) do
      assert length(all.states) == length(@observations)
      assert_same(kept.states, [List.last(all.states)])
      assert_same(kept.state_covs, [List.last(all.state_covs)])

      for field <- Map.keys(all) -- [:states, :state_covs] do
        assert_same(Map.fetch!(kept, field), Map.fetch!(all, field))
      end
    end
  end

  # Device tensors compare by buffer reference, so compare their contents. A
  # compiler may also round differently once the accumulator shape changes.
  defp assert_same(%Nx.Tensor{} = actual, %Nx.Tensor{} = expected) do
    assert Nx.shape(actual) == Nx.shape(expected)
    assert Nx.type(actual) == Nx.type(expected)

    for {a, e} <- Enum.zip(Nx.to_flat_list(actual), Nx.to_flat_list(expected)) do
      assert_in_delta a, e, 1.0e-10
    end
  end

  defp assert_same(actual, expected) when is_list(actual) and is_list(expected) do
    assert length(actual) == length(expected)
    Enum.zip_with(actual, expected, &assert_same/2)
  end

  defp assert_same(actual, expected), do: assert(actual == expected)

  for fused <- [false, true] do
    @tag capture_log: true
    test "scalar sampler keeps only the last step, fused: #{fused}" do
      run = fn opts ->
        GibbsSampler.sample(@observations, 3, 10.0, 1.0, 0.5, 0.5, @controls ++ opts)
      end

      assert_terminal_of(
        run.(fused: unquote(fused), retain: :terminal),
        run.(fused: unquote(fused))
      )
    end

    @tag capture_log: true
    test "structured sampler keeps only the last step, fused: #{fused}" do
      spec = Components.local_linear_trend_spec(initial_level: 10.0)
      run = &GibbsSampler.sample_structured(@observations, spec, 3, @controls ++ &1)

      assert_terminal_of(
        run.(fused: unquote(fused), retain: :terminal),
        run.(fused: unquote(fused))
      )
    end
  end

  @tag capture_log: true
  test "spike-and-slab sampler keeps only the last step" do
    x = for i <- 1..10, do: [:math.sin(i), :math.cos(i)]

    spec =
      Components.compose_specs(
        Components.local_level_spec(initial_state: 10.0),
        Components.regression_spec(x, mode: :spike_and_slab)
      )

    run = &GibbsSampler.sample_structured(@observations, spec, 3, @controls ++ &1)
    assert_terminal_of(run.(retain: :terminal), run.([]))
  end
end
