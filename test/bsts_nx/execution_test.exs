defmodule BstsNx.ExecutionTest do
  use ExUnit.Case, async: true

  alias BstsNx.Execution

  test "exposes the Nx missing-LU error fragment as an upgrade canary" do
    # Compare this canary with Nx release notes/source on every Nx upgrade.
    assert Execution.lu_missing_fragment() == "Nx.Backend.lu/3 not implemented"
  end

  test "recognizes only RuntimeErrors containing the current missing-LU fragment" do
    assert Execution.backend_lu_missing?(%RuntimeError{
             message: "backend error: Nx.Backend.lu/3 not implemented for TestBackend"
           })

    refute Execution.backend_lu_missing?(%RuntimeError{
             message: "TestBackend does not support LU decomposition"
           })

    refute Execution.backend_lu_missing?(%ArgumentError{message: Execution.lu_missing_fragment()})
  end

  test "requires an explicit MCMC fallback option" do
    assert Execution.explicit_mcmc_fallback?(fallback: :mcmc)
    assert Execution.explicit_mcmc_fallback?(allow_mcmc_fallback: true)
    refute Execution.explicit_mcmc_fallback?([])
    refute Execution.explicit_mcmc_fallback?(fallback: :other)
  end

  test "resolves explicit and legacy execution modes" do
    assert Execution.resolve_mode!(mode: :operational) == :operational
    assert Execution.resolve_mode!(mode: :bayesian) == :bayesian
    assert Execution.resolve_mode!(method: :filter) == :operational
    assert Execution.resolve_mode!(method: :mcmc) == :bayesian
    assert Execution.resolve_mode!([], :bayesian) == :bayesian
    assert Execution.resolve_mode!([], :operational) == :operational
    assert Execution.resolve_mode!([mode: :operational], :bayesian) == :operational
    assert Execution.resolve_mode!([method: :filter], :bayesian) == :operational

    assert Execution.resolve_mode!(mode: :operational, method: :unsupported) == :operational
  end

  test "rejects invalid explicit and legacy execution modes" do
    assert_raise ArgumentError, ~r/mode must be :operational or :bayesian/, fn ->
      Execution.resolve_mode!(mode: :unsupported)
    end

    assert_raise ArgumentError, ~r/method must be :filter or :mcmc/, fn ->
      Execution.resolve_mode!(method: :unsupported)
    end
  end

  test "measures a zero-arity function and returns its result" do
    assert {elapsed_us, :result} = Execution.measure(fn -> :result end)
    assert is_integer(elapsed_us)
    assert elapsed_us >= 0
  end

  test "builds canonical execution metadata" do
    assert Execution.metadata(:operational, :elixir_nx, :structured_filter, 1_001,
             baseline: :forecast,
             prepared?: true,
             fallback?: true,
             fallback_reason: "test fallback",
             warnings: ["test warning"]
           ) == %{
             mode: :operational,
             engine: :elixir_nx,
             method_used: :structured_filter,
             elapsed_ms: 2,
             backend: inspect(Nx.default_backend()),
             baseline: :forecast,
             prepared?: true,
             fallback?: true,
             fallback_reason: "test fallback",
             warnings: ["test warning"]
           }
  end

  test "uses defaults for omitted execution metadata options" do
    assert Execution.metadata(:operational, :elixir_nx, :scalar_filter, 1_500) == %{
             mode: :operational,
             engine: :elixir_nx,
             method_used: :scalar_filter,
             elapsed_ms: 2,
             backend: inspect(Nx.default_backend()),
             baseline: nil,
             prepared?: false,
             fallback?: false,
             fallback_reason: nil,
             warnings: []
           }
  end

  test "rejects invalid execution metadata categories" do
    for {mode, engine, method} <- [
          {:bogus, :elixir_nx, :scalar_filter},
          {:operational, :bogus, :scalar_filter},
          {:operational, :elixir_nx, :bogus}
        ] do
      assert_raise ArgumentError, fn ->
        Execution.metadata(mode, engine, method, 0)
      end
    end
  end

  test "raises an actionable error for an unsupported structured filter" do
    error = %RuntimeError{message: "Nx.Backend.lu/3 not implemented for TestBackend"}

    raised =
      assert_raise RuntimeError, ~r/structured operational filter is unsupported/, fn ->
        Execution.raise_structured_filter_unsupported!(error)
      end

    assert raised.message =~ "No MCMC fallback was run"
    assert raised.message =~ "fallback: :mcmc"
    assert raised.message =~ "mode: :bayesian"
    assert raised.message =~ error.message
  end

  test "classifies the three operational rescue routes" do
    lu_error = %RuntimeError{message: "Nx.Backend.lu/3 not implemented for TestBackend"}
    other_error = %RuntimeError{message: "something else"}

    cases = [
      {lu_error, [fallback: :mcmc], :mcmc_fallback},
      {lu_error, [], :clear_unsupported_raise},
      {other_error, [fallback: :mcmc], :reraise}
    ]

    Enum.each(cases, fn {error, opts, expected_route} ->
      # Mirrors the cond in CounterfactualStudy.run_with_operational_runner/3; update both together.
      route =
        cond do
          Execution.backend_lu_missing?(error) and Execution.explicit_mcmc_fallback?(opts) ->
            :mcmc_fallback

          Execution.backend_lu_missing?(error) ->
            :clear_unsupported_raise

          true ->
            :reraise
        end

      assert route == expected_route
    end)
  end
end
