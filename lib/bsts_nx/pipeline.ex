defmodule BstsNx.Pipeline do
  @moduledoc """
  End-to-end counterfactual attribution pipeline.

  Operational mode is the default: it delegates to `BstsNx.Operational` for a
  forecast-first fixed-variance counterfactual, then passes the result to
  `SpotAttributor.attribute/4`.

  Bayesian mode remains available with `mode: :bayesian`: it chains
  `CausalImpact.estimate_structured/5` with
  `SpotAttributor.attribute_posterior/5` to propagate posterior draws through
  attribution for offline analysis.

  ## Usage

      spec = Components.compose_specs(
        Components.local_level_spec(initial_state: 50.0),
        Components.seasonal_spec(7)
      )

      spots = [
        %{id: "spot_1", window_start: 0, window_end: 5},
        %{id: "spot_2", window_start: 3, window_end: 8}
      ]

      result = Pipeline.run(observations, {1, 70}, {71, 84}, spots, spec)

      result.attributions      # SpotAttributor result with per-spot lifts
      result.summary           # operational counterfactual summary
      result.execution         # explicit method/baseline/backend metadata
  """

  alias BstsNx.CausalImpact
  alias BstsNx.CounterfactualStudy
  alias BstsNx.Execution
  alias BstsNx.SpotAttributor

  @typedoc "Full pipeline result."
  @type pipeline_result :: %{
          attributions: SpotAttributor.attribution_result(),
          causal_impact: CausalImpact.impact_result() | nil,
          summary: map(),
          counterfactual: SpotAttributor.counterfactual() | nil,
          execution: Execution.t()
        }

  @doc """
  Runs the full attribution pipeline.

  ## Parameters

    * `observations` — full time series (list of numbers)
    * `pre_period` — `{start, end}` (1-based inclusive) for model fitting
    * `post_period` — `{start, end}` (1-based inclusive) for impact assessment;
      gaps after `pre_period` are allowed
    * `spots` — list of spot maps with 0-based half-open windows
      `[window_start, window_end)` relative to the post-period start
    * `spec` — `%BstsNx.ModelSpec{}` defining the state-space model
    * `opts` — keyword options (see below)

  ## Options

  Forwarded to `CausalImpact.estimate_structured/5`:

    * `:mode` — `:operational` (default filter baseline) or `:bayesian`
      (posterior MCMC propagation)
    * `:num_samples` — posterior draws (default: 200)
    * `:burn_in` — burn-in period (default: `num_samples / 2`)
    * `:thin` — thinning interval (default: 1)
    * `:seed` — integer PRNG seed
    * `:key` — `Nx.Random` key (overrides `:seed`)

  Forwarded to `SpotAttributor.attribute_posterior/5`:

    * `:alpha` — significance level for CIs (default: 0.05)
    * `:shapley_samples` — MC permutations, used only with
      `value_fn_mode: :exact_lift` on groups of more than 12 spots
    * `:decay` — diminishing-returns decay factor (default: 0.7)

  ## Examples

      iex> :rand.seed(:exsss, {100, 101, 102})
      iex> pre = Enum.map(1..30, fn _ -> 50.0 + :rand.normal() * 2 end)
      iex> post = Enum.map(1..10, fn _ -> 55.0 + :rand.normal() * 2 end)
      iex> obs = pre ++ post
      iex> spec = BstsNx.Components.local_level_spec(initial_state: 50.0, initial_cov: 10.0)
      iex> spots = [%{id: "s1", window_start: 0, window_end: 5}]
      iex> result = BstsNx.Pipeline.run(obs, {1, 30}, {31, 40}, spots, spec, num_samples: 5, burn_in: 2, seed: 42)
      iex> length(result.attributions.attributions)
      1
  """
  @spec run(
          [number()],
          {pos_integer(), pos_integer()},
          {pos_integer(), pos_integer()},
          [SpotAttributor.spot()],
          BstsNx.ModelSpec.t(),
          keyword()
        ) :: pipeline_result()
  def run(observations, pre_period, post_period, spots, spec, opts \\ []) do
    mode = Execution.resolve_mode!(opts, :operational)

    %CounterfactualStudy{
      observations: observations,
      pre_period: pre_period,
      post_period: post_period,
      spots: spots,
      model: spec,
      mode: mode
    }
    |> CounterfactualStudy.run(opts)
    |> project_result()
  end

  defp project_result(%CounterfactualStudy.Result{evidence: {:posterior, impact}} = result) do
    %{
      attributions: result.attributions,
      causal_impact: impact,
      summary: result.summary,
      counterfactual: nil,
      execution: result.execution
    }
  end

  defp project_result(%CounterfactualStudy.Result{evidence: {:moments, counterfactual}} = result) do
    %{
      attributions: result.attributions,
      causal_impact: nil,
      summary: result.summary,
      counterfactual: counterfactual,
      execution: result.execution
    }
  end
end
