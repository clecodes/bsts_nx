defmodule BstsNx.CounterfactualStudyTest do
  use ExUnit.Case, async: true

  alias BstsNx.{Components, CounterfactualStudy}
  alias BstsNx.CounterfactualStudy.Result

  test "requires new callers to choose an execution mode" do
    assert_raise ArgumentError, ~r/keys must also be given.*:mode/s, fn ->
      struct!(CounterfactualStudy,
        observations: [1.0, 2.0],
        pre_period: {1, 1},
        post_period: {2, 2},
        model: :local_level
      )
    end
  end

  test "returns tagged moment evidence from the operational engine" do
    study = %CounterfactualStudy{
      observations: [10.0, 10.0, 12.0, 15.0, 17.0],
      pre_period: {1, 2},
      post_period: {4, 5},
      model:
        Components.local_level_spec(
          initial_state: 10.0,
          initial_cov: 1.0,
          process_var: 0.01,
          obs_var: 0.1
        ),
      mode: :operational,
      spots: [%{id: "campaign", window_start: 0, window_end: 2}]
    }

    assert %Result{
             evidence: {:moments, counterfactual},
             execution: %{mode: :operational},
             attributions: %{attributions: [%{spot_id: "campaign"}]}
           } = result = CounterfactualStudy.run(study)

    assert result.summary.actual == [15.0, 17.0]
    assert length(counterfactual.mean) == 2
  end

  test "resolves the operational local-level model from rank-one tensor observations" do
    study = %CounterfactualStudy{
      observations: Nx.tensor([10.0, 10.0, 15.0]),
      pre_period: {1, 2},
      post_period: {3, 3},
      model: :local_level,
      mode: :operational,
      spots: []
    }

    assert %Result{evidence: {:moments, _}, summary: %{actual: [15.0]}} =
             CounterfactualStudy.run(study)
  end

  test "returns tagged posterior evidence from the Bayesian engine" do
    study = %CounterfactualStudy{
      observations: [10.0, 10.5, 11.0, 14.0],
      pre_period: {1, 3},
      post_period: {4, 4},
      model: :local_level,
      mode: :bayesian,
      spots: []
    }

    assert %Result{
             evidence: {:posterior, impact},
             execution: %{mode: :bayesian, method_used: :elixir_mcmc},
             attributions: %{attributions: []}
           } =
             result =
             CounterfactualStudy.run(study,
               num_samples: 1,
               burn_in: 0,
               seed: 42,
               fused: false
             )

    assert impact.actual == [14.0]
    assert result.summary.cumulative_effect.mean == hd(impact.cumulative_effects)
  end

  test "normalizes rank-one tensor observations for the Bayesian engine" do
    study = %{local_level_study(:bayesian) | observations: Nx.tensor([10.0, 10.5, 11.0, 14.0])}

    assert %Result{evidence: {:posterior, %{actual: [14.0]}}} =
             CounterfactualStudy.run(study,
               num_samples: 1,
               burn_in: 0,
               seed: 42,
               fused: false
             )
  end

  test "only an explicit LU fallback reruns the same local-level model through Bayesian MCMC" do
    study = local_level_study(:operational)
    error_message = "Nx.Backend.lu/3 not implemented for TestBackend"
    failing_runner = fn _study, _opts -> raise RuntimeError, error_message end

    fallback_opts = [
      fallback: :mcmc,
      x0: 7.0,
      p0: 2.0,
      q: 0.2,
      r: 0.3,
      num_samples: 1,
      burn_in: 0,
      seed: 42,
      fused: false
    ]

    fallback =
      CounterfactualStudy.run_with_operational_runner(study, fallback_opts, failing_runner)

    direct =
      CounterfactualStudy.run(%{study | mode: :bayesian},
        initial_state: 7.0,
        initial_cov: 2.0,
        process_var: 0.2,
        obs_var: 0.3,
        num_samples: 1,
        burn_in: 0,
        seed: 42,
        fused: false
      )

    assert fallback.evidence == direct.evidence
    assert fallback.execution.mode == :bayesian
    assert fallback.execution.method_used == :elixir_mcmc
    assert fallback.execution.fallback?
    assert fallback.execution.fallback_reason == error_message
  end

  test "rejects an implicit LU fallback and reraises unrelated operational failures" do
    study = local_level_study(:operational)

    assert_raise RuntimeError, ~r/No MCMC fallback was run/, fn ->
      CounterfactualStudy.run_with_operational_runner(study, [], fn _study, _opts ->
        raise RuntimeError, "Nx.Backend.lu/3 not implemented for TestBackend"
      end)
    end

    assert_raise RuntimeError, "unrelated failure", fn ->
      CounterfactualStudy.run_with_operational_runner(study, [fallback: :mcmc], fn
        _study, _opts -> raise RuntimeError, "unrelated failure"
      end)
    end
  end

  defp local_level_study(mode) do
    %CounterfactualStudy{
      observations: [10.0, 10.5, 11.0, 14.0],
      pre_period: {1, 3},
      post_period: {4, 4},
      model: :local_level,
      mode: mode,
      spots: []
    }
  end
end
