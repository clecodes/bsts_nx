defmodule BstsNx.PosteriorTest do
  use ExUnit.Case, async: true

  alias BstsNx.{Diagnostics, ModelSpec, Posterior}

  test "normalizes scalar draws into one interpreted chain" do
    samples = [
      scalar_sample(1.0, 2.0),
      scalar_sample(2.0, 4.0),
      scalar_sample(3.0, 6.0)
    ]

    posterior = Posterior.interpret(samples)

    assert %Posterior{
             family: :scalar,
             raw_chains: [^samples],
             chain_count: 1,
             draw_counts: [3]
           } = posterior

    assert posterior.traces.process_var == [[1.0, 2.0, 3.0]]
    assert posterior.traces.obs_var == [[2.0, 4.0, 6.0]]

    assert posterior.summaries.process_var == %{
             draw_count: 3,
             mean: 2.0,
             sd: 1.0,
             hpd_interval: {1.0, 3.0}
           }
  end

  test "delegates multi-chain convergence diagnostics and preserves chain lengths" do
    q_chains = [
      [1.0, 1.2, 0.9, 1.1, 1.05, 0.95],
      [1.1, 1.0, 1.3, 0.8, 1.15, 1.05]
    ]

    chains =
      Enum.map(q_chains, fn chain ->
        Enum.map(chain, fn process_var -> scalar_sample(process_var, process_var + 2.0) end)
      end)

    posterior = Posterior.interpret(chains)

    assert posterior.chain_count == 2
    assert posterior.draw_counts == [6, 6]

    posterior.traces.process_var
    |> List.flatten()
    |> Enum.zip(List.flatten(q_chains))
    |> Enum.each(fn {actual, expected} -> assert_in_delta actual, expected, 1.0e-6 end)

    assert posterior.summaries.process_var.draw_count == 12

    diagnostics = posterior.convergence.by_parameter.process_var
    assert diagnostics.r_hat == Diagnostics.r_hat(posterior.traces.process_var)

    assert diagnostics.ess ==
             Diagnostics.effective_sample_size(posterior.traces.process_var)

    refute diagnostics.converged?
    assert posterior.convergence.policy == %{max_r_hat: 1.1, min_ess: 100.0}
  end

  test "interprets selected structured variances, coefficients, and inclusion probabilities" do
    samples = [
      structured_sample([1.0, 9.0, 10.0], [0.5, -0.5], [1, 0], 2.0),
      structured_sample([2.0, 8.0, 20.0], [1.0, -1.0], [1, 1], 3.0),
      structured_sample([3.0, 7.0, 30.0], [1.5, -1.5], [0, 0], 4.0)
    ]

    posterior = Posterior.interpret(samples, spec: selected_q_spec())
    all_q_posterior = Posterior.interpret(samples)

    assert posterior.family == :structured
    assert posterior.traces[{:q, 0}] == [[1.0, 2.0, 3.0]]
    assert posterior.traces[{:q, 2}] == [[10.0, 20.0, 30.0]]
    refute Map.has_key?(posterior.traces, {:q, 1})
    assert all_q_posterior.traces[{:q, 1}] == [[9.0, 8.0, 7.0]]
    assert posterior.traces[{:regression_beta, 0}] == [[0.5, 1.0, 1.5]]
    assert posterior.traces[{:regression_beta, 1}] == [[-0.5, -1.0, -1.5]]
    assert posterior.inclusion_probabilities == %{0 => 2.0 / 3.0, 1 => 1.0 / 3.0}
  end

  test "delegates single-chain diagnostics and applies an explicit policy" do
    samples =
      Enum.map([1.0, 1.2, 0.9, 1.1, 1.05, 0.95], fn process_var ->
        scalar_sample(process_var, process_var + 1.0)
      end)

    posterior = Posterior.interpret(samples, max_r_hat: 1.05, min_ess: 4)
    trace = hd(posterior.traces.process_var)
    diagnostics = posterior.convergence.by_parameter.process_var

    assert diagnostics.r_hat == Diagnostics.split_r_hat(trace)
    assert diagnostics.ess == Diagnostics.ess_single(trace)

    assert diagnostics.converged? ==
             (is_number(diagnostics.r_hat) and diagnostics.r_hat < 1.05 and
                is_number(diagnostics.ess) and diagnostics.ess > 4)
  end

  test "rejects empty, mixed-family, inconsistent, and non-finite draws" do
    assert_raise ArgumentError, ~r/non-empty/, fn -> Posterior.interpret([]) end
    assert_raise ArgumentError, ~r/chains must be non-empty/, fn -> Posterior.interpret([[]]) end

    assert_raise ArgumentError, ~r/one sampler family/, fn ->
      Posterior.interpret([
        scalar_sample(1.0, 1.0),
        structured_sample([1.0], [0.0], [0], 1.0)
      ])
    end

    assert_raise ArgumentError, ~r/one Q dimension/, fn ->
      Posterior.interpret([
        structured_sample([1.0], [0.0], [0], 1.0),
        structured_sample([1.0, 2.0], [0.0], [0], 1.0)
      ])
    end

    assert_raise ArgumentError, ~r/non-finite.*process_var/, fn ->
      Posterior.interpret([
        %{scalar_sample(1.0, 1.0) | process_var: Nx.Constants.nan()}
      ])
    end

    assert_raise ArgumentError, ~r/obs_var/, fn ->
      Posterior.interpret([Map.delete(scalar_sample(1.0, 1.0), :obs_var)])
    end

    assert_raise ArgumentError, ~r/one regression_beta dimension/, fn ->
      Posterior.interpret([
        structured_sample([1.0], [0.0], [0], 1.0),
        structured_sample([1.0], [0.0, 1.0], [0], 1.0)
      ])
    end
  end

  defp scalar_sample(process_var, obs_var) do
    %{
      states: [Nx.tensor(0.0)],
      process_var: Nx.tensor(process_var),
      obs_var: Nx.tensor(obs_var)
    }
  end

  defp structured_sample(q_diagonal, beta, gamma, obs_var) do
    %{
      states: [Nx.tensor([0.0, 0.0, 0.0])],
      q_matrix: Nx.make_diagonal(Nx.tensor(q_diagonal, type: {:f, 64})),
      regression_beta: Nx.tensor(beta, type: {:f, 64}),
      regression_gamma: gamma,
      obs_var: Nx.tensor(obs_var, type: {:f, 64})
    }
  end

  defp selected_q_spec do
    %ModelSpec{
      f: Nx.eye(3),
      h: Nx.tensor([[1.0, 0.0, 0.0]]),
      x0: Nx.tensor([0.0, 0.0, 0.0]),
      p0: Nx.eye(3),
      obs_var: 1.0,
      q_specs: [%{dim_index: 0}, %{dim_index: 2}]
    }
  end
end
