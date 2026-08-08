defmodule BstsNx.CounterfactualStudy do
  @moduledoc """
  An explicit counterfactual study across Bayesian and operational engines.

  A study names the observations, 1-based inclusive pre/post periods, model,
  spot windows, and execution mode. New callers choose the mode explicitly;
  legacy high-level APIs retain their existing defaults through adapters.
  """

  alias BstsNx.CausalImpact
  alias BstsNx.Components
  alias BstsNx.Execution
  alias BstsNx.ModelBuilder
  alias BstsNx.ModelSpec
  alias BstsNx.Operational
  alias BstsNx.SpotAttributor
  alias BstsNx.Validation

  @enforce_keys [:observations, :pre_period, :post_period, :model, :mode]
  defstruct @enforce_keys ++ [spots: []]

  @type model :: :local_level | ModelSpec.t()
  @type mode :: :operational | :bayesian

  @type t :: %__MODULE__{
          observations: [number() | nil | atom() | Nx.t()] | Nx.t(),
          pre_period: {pos_integer(), pos_integer()},
          post_period: {pos_integer(), pos_integer()},
          model: model(),
          mode: mode(),
          spots: [SpotAttributor.spot()]
        }

  defmodule Result do
    @moduledoc """
    Canonical counterfactual-study output with tagged engine evidence.
    """

    @enforce_keys [:summary, :evidence, :attributions, :execution]
    defstruct @enforce_keys

    @type evidence ::
            {:posterior, BstsNx.CausalImpact.impact_result()}
            | {:moments, BstsNx.SpotAttributor.counterfactual()}

    @type t :: %__MODULE__{
            summary: map(),
            evidence: evidence(),
            attributions: BstsNx.SpotAttributor.attribution_result(),
            execution: BstsNx.Execution.t()
          }
  end

  @doc """
  Runs a counterfactual study through its explicitly selected engine.
  """
  @spec run(t(), keyword()) :: Result.t()
  def run(study, opts \\ [])

  def run(%__MODULE__{mode: :operational} = study, opts) do
    run_with_operational_runner(study, opts, &run_operational!/2)
  end

  def run(
        %__MODULE__{
          mode: :bayesian,
          observations: observations,
          pre_period: pre_period,
          post_period: post_period,
          spots: spots,
          model: model
        },
        opts
      )
      when model == :local_level or is_struct(model, ModelSpec) do
    observations = observation_list(observations)
    {post_start, post_end} = post_period
    Validation.validate_spot_windows!(spots, post_end - post_start + 1)
    {attribution_opts, impact_opts} = split_options(opts)

    {elapsed_us, {impact, summary, attributions}} =
      Execution.measure(fn ->
        impact =
          case model do
            :local_level ->
              CausalImpact.estimate(observations, pre_period, post_period, impact_opts)

            %ModelSpec{} = spec ->
              CausalImpact.estimate_structured(
                observations,
                pre_period,
                post_period,
                spec,
                impact_opts
              )
          end

        summary = CausalImpact.summary(impact, alpha: Keyword.get(impact_opts, :alpha, 0.05))

        attributions =
          SpotAttributor.attribute_posterior(
            impact.actual,
            spots,
            impact.counterfactual,
            0.0,
            attribution_opts
          )

        {impact, summary, attributions}
      end)

    %Result{
      summary: summary,
      evidence: {:posterior, impact},
      attributions: attributions,
      execution: Execution.metadata(:bayesian, :elixir_nx, :elixir_mcmc, elapsed_us)
    }
  end

  def run(%__MODULE__{mode: mode}, _opts) when mode not in [:operational, :bayesian] do
    raise ArgumentError, "mode must be :operational or :bayesian, got: #{inspect(mode)}"
  end

  def run(%__MODULE__{model: model}, _opts) do
    raise ArgumentError,
          "model must be :local_level or a BstsNx.ModelSpec, got: #{inspect(model)}"
  end

  @doc false
  @spec run_with_operational_runner(t(), keyword(), (t(), keyword() -> Result.t())) ::
          Result.t()
  def run_with_operational_runner(
        %__MODULE__{mode: :operational} = study,
        opts,
        operational_runner
      )
      when is_function(operational_runner, 2) do
    try do
      operational_runner.(study, opts)
    rescue
      error ->
        stacktrace = __STACKTRACE__

        cond do
          Execution.backend_lu_missing?(error) and Execution.explicit_mcmc_fallback?(opts) ->
            {fallback_study, fallback_opts} = bayesian_fallback(study, opts)

            fallback_study
            |> run(fallback_opts)
            |> mark_fallback(Exception.message(error))

          Execution.backend_lu_missing?(error) ->
            Execution.raise_structured_filter_unsupported!(error)

          true ->
            reraise error, stacktrace
        end
    end
  end

  defp run_operational!(%__MODULE__{model: :local_level} = study, opts) do
    spec =
      Components.local_level_spec(
        initial_state: Keyword.get(opts, :x0, first_pre_observation(study)),
        initial_cov: Keyword.get(opts, :p0, 1.0),
        process_var: Keyword.get(opts, :q, 1.0),
        obs_var: Keyword.get(opts, :r, 1.0)
      )

    run_operational!(%{study | model: spec}, opts)
  end

  defp run_operational!(
         %__MODULE__{
           observations: observations,
           pre_period: pre_period,
           post_period: post_period,
           spots: spots,
           model: %ModelSpec{} = spec
         },
         opts
       ) do
    result = Operational.run(observations, pre_period, post_period, spots, spec, opts)

    %Result{
      summary: result.summary,
      evidence: {:moments, result.counterfactual},
      attributions: result.attributions,
      execution: result.execution
    }
  end

  defp run_operational!(%__MODULE__{model: model}, _opts) do
    raise ArgumentError,
          "model must be :local_level or a BstsNx.ModelSpec, got: #{inspect(model)}"
  end

  defp mark_fallback(%Result{} = result, reason) do
    execution = %{result.execution | fallback?: true, fallback_reason: reason}
    %{result | execution: execution}
  end

  defp bayesian_fallback(%__MODULE__{model: :local_level} = study, opts) do
    fallback_opts =
      opts
      |> Keyword.put(
        :initial_state,
        Keyword.get(opts, :x0, first_pre_observation(study))
      )
      |> Keyword.put(:initial_cov, Keyword.get(opts, :p0, 1.0))
      |> Keyword.put(:process_var, Keyword.get(opts, :q, 1.0))
      |> Keyword.put(:obs_var, Keyword.get(opts, :r, 1.0))

    {%{study | mode: :bayesian}, fallback_opts}
  end

  defp bayesian_fallback(%__MODULE__{} = study, opts) do
    {%{study | mode: :bayesian}, opts}
  end

  # Seed the default initial state from the PRE-period's first observation,
  # not the full series' (they differ when pre_start > 1) — parity with the
  # analyze_filter! review fix that landed on main.
  defp first_pre_observation(%__MODULE__{
         observations: observations,
         pre_period: {pre_start, pre_end}
       }) do
    observations
    |> observation_list()
    |> Enum.slice(pre_start - 1, pre_end - pre_start + 1)
    |> ModelBuilder.first_obs()
  end

  defp observation_list(%Nx.Tensor{} = observations) do
    if Nx.rank(observations) != 1 do
      raise ArgumentError,
            "observations must be a rank-1 tensor, got shape #{inspect(Nx.shape(observations))}"
    end

    Nx.to_flat_list(observations)
  end

  defp observation_list(observations), do: observations

  defp split_options(opts) do
    attribution_keys = [:alpha, :shapley_samples, :n_samples, :decay, :key, :value_fn_mode]
    study_keys = [:mode, :method, :shapley_samples, :n_samples, :decay, :value_fn_mode]

    attribution_opts =
      opts
      |> Keyword.take(attribution_keys)
      |> Validation.attribution_options()

    {attribution_opts, Keyword.drop(opts, study_keys)}
  end
end
