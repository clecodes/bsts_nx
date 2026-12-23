defmodule BstsNx.Posterior do
  @moduledoc """
  Canonical interpretation of scalar and structured posterior draws.

  Raw sampler maps remain available in chain-major order while common traces,
  summaries, inclusion probabilities, and convergence diagnostics are derived
  once for downstream workflows.
  """

  alias BstsNx.Diagnostics

  @enforce_keys [
    :family,
    :raw_chains,
    :traces,
    :summaries,
    :inclusion_probabilities,
    :convergence,
    :chain_count,
    :draw_counts
  ]
  defstruct @enforce_keys

  @type family :: :scalar | :structured
  @type parameter ::
          :obs_var
          | :process_var
          | {:q, non_neg_integer()}
          | {:regression_beta, non_neg_integer()}

  @type summary :: %{
          draw_count: pos_integer(),
          mean: float(),
          sd: float() | :nan,
          hpd_interval: {float(), float()} | :nan
        }

  @type parameter_diagnostics :: %{
          r_hat: float() | :nan,
          ess: float() | :nan,
          converged?: boolean()
        }

  @type convergence_group :: parameter_diagnostics()

  @type convergence :: %{
          by_parameter: %{parameter() => parameter_diagnostics()},
          observation_variance: convergence_group(),
          process_variances: convergence_group(),
          overall: convergence_group(),
          policy: %{max_r_hat: float(), min_ess: float()}
        }

  @type t :: %__MODULE__{
          family: family(),
          raw_chains: [[map()]],
          traces: %{parameter() => [[float()]]},
          summaries: %{parameter() => summary()},
          inclusion_probabilities: %{non_neg_integer() => float()},
          convergence: convergence(),
          chain_count: pos_integer(),
          draw_counts: [pos_integer()]
        }

  @doc """
  Interprets one flat chain or a chain-major list of posterior sample maps.

  Scalar draws expose `:process_var` and `:obs_var` traces. Structured draws
  expose `:obs_var`, Q-diagonal traces as `{:q, index}`, regression
  coefficients as `{:regression_beta, index}`, and regression-gamma inclusion
  probabilities by coefficient index.

  ## Options

    * `:spec` — for structured draws, restricts Q traces and process
      convergence to the dimensions named by `spec.q_specs`
    * `:hpd_level` — probability mass for summary HPD intervals (default: 0.95)
    * `:max_r_hat` — strict convergence ceiling (default: 1.1)
    * `:min_ess` — strict convergence floor (default: 100)

  One chain uses split R-hat and single-chain ESS. Multiple chains use the
  multi-chain R-hat and `multi_chain_ess/1` in `BstsNx.Diagnostics`. Unequal chain
  lengths remain intact in `raw_chains`; diagnostics apply the truncation
  policy documented by `BstsNx.Diagnostics`.

  `convergence.overall` covers the variances and the regression coefficients.
  A coefficient that never changes in any draw, such as a spike-and-slab
  regressor that is never included, has no diagnostics and is left out.
  """
  @spec interpret([map()] | [[map()]], keyword()) :: t()
  def interpret(samples_or_chains, opts \\ []) do
    chains = normalize_chains!(samples_or_chains)
    family = detect_family!(chains)
    hpd_level = Keyword.get(opts, :hpd_level, 0.95)
    traces = extract_traces(chains, family, opts)
    policy = convergence_policy!(opts)

    %__MODULE__{
      family: family,
      raw_chains: chains,
      traces: traces,
      summaries:
        Map.new(traces, fn {parameter, chains} -> {parameter, summarize(chains, hpd_level)} end),
      inclusion_probabilities: inclusion_probabilities(chains, family),
      convergence: interpret_convergence(traces, family, policy),
      chain_count: length(chains),
      draw_counts: Enum.map(chains, &length/1)
    }
  end

  defp normalize_chains!([]), do: raise(ArgumentError, "posterior samples must be non-empty")

  defp normalize_chains!([first | _] = samples) when is_map(first) do
    if Enum.all?(samples, &is_map/1) do
      [samples]
    else
      raise ArgumentError, "posterior samples must contain only sample maps"
    end
  end

  defp normalize_chains!([first | _] = chains) when is_list(first) do
    cond do
      Enum.any?(chains, &(&1 == [])) ->
        raise ArgumentError, "posterior chains must be non-empty"

      Enum.all?(chains, fn chain -> is_list(chain) and Enum.all?(chain, &is_map/1) end) ->
        chains

      true ->
        raise ArgumentError, "posterior chains must contain only sample maps"
    end
  end

  defp normalize_chains!(samples) do
    raise ArgumentError,
          "posterior samples must be a flat chain or a chain-major list, got: #{inspect(samples)}"
  end

  defp detect_family!(chains) do
    families =
      for chain <- chains,
          sample <- chain,
          do: sample_family!(sample)

    case Enum.uniq(families) do
      [family] -> family
      _ -> raise ArgumentError, "posterior samples must use one sampler family"
    end
  end

  defp sample_family!(%{q_matrix: _}), do: :structured
  defp sample_family!(%{process_var: _}), do: :scalar

  defp sample_family!(sample) do
    raise ArgumentError,
          "posterior sample must contain :process_var or :q_matrix, got: #{inspect(sample)}"
  end

  defp extract_traces(chains, :scalar, _opts) do
    %{
      process_var: map_chains(chains, &sample_scalar!(&1, :process_var)),
      obs_var: map_chains(chains, &sample_scalar!(&1, :obs_var))
    }
  end

  defp extract_traces(chains, :structured, opts) do
    diagonal_chains = map_chains(chains, &q_diagonal!/1)
    dimensions = diagonal_chains |> Enum.flat_map(& &1) |> Enum.map(&length/1) |> Enum.uniq()

    q_dimension =
      case dimensions do
        [dimension] -> dimension
        _ -> raise ArgumentError, "structured posterior samples must use one Q dimension"
      end

    q_indices = q_indices!(Keyword.get(opts, :spec), q_dimension)

    q_traces =
      Map.new(q_indices, fn index ->
        {{:q, index},
         Enum.map(diagonal_chains, fn chain -> Enum.map(chain, &Enum.at(&1, index)) end)}
      end)

    beta_traces = regression_beta_traces(chains)

    q_traces
    |> Map.merge(beta_traces)
    |> Map.put(:obs_var, map_chains(chains, &sample_scalar!(&1, :obs_var)))
  end

  defp q_diagonal!(%{q_matrix: %Nx.Tensor{} = q_matrix}) do
    case Nx.shape(q_matrix) do
      {dimension, dimension} ->
        q_matrix
        |> Nx.take_diagonal()
        |> Nx.to_flat_list()
        |> Enum.map(&scalar_value!(&1, :q_matrix))

      shape ->
        raise ArgumentError, "q_matrix must be square, got shape #{inspect(shape)}"
    end
  end

  defp q_diagonal!(sample) do
    raise ArgumentError,
          "structured posterior sample must contain a tensor :q_matrix, got: #{inspect(sample)}"
  end

  defp q_indices!(nil, dimension), do: dimension_indices(dimension)

  defp q_indices!(%BstsNx.ModelSpec{q_specs: q_specs}, dimension) do
    indices = Enum.map(q_specs, &Map.fetch!(&1, :dim_index))

    if Enum.any?(indices, &(not is_integer(&1) or &1 < 0 or &1 >= dimension)) do
      raise ArgumentError,
            "spec q_specs must reference Q dimensions in 0..#{dimension - 1}, got: #{inspect(indices)}"
    end

    Enum.uniq(indices)
  end

  defp q_indices!(spec, _dimension) do
    raise ArgumentError, "spec must be a BstsNx.ModelSpec, got: #{inspect(spec)}"
  end

  defp regression_beta_traces(chains) do
    beta_vectors = map_chains(chains, &regression_beta_vector/1)
    flattened = Enum.flat_map(beta_vectors, & &1)

    dimensions =
      Enum.map(flattened, fn value ->
        if is_nil(value), do: nil, else: length(value)
      end)

    case Enum.uniq(dimensions) do
      [nil] ->
        %{}

      [dimension] when is_integer(dimension) ->
        Map.new(dimension_indices(dimension), fn index ->
          {{:regression_beta, index},
           Enum.map(beta_vectors, fn chain -> Enum.map(chain, &Enum.at(&1, index)) end)}
        end)

      _ ->
        raise ArgumentError,
              "structured posterior samples must use one regression_beta dimension"
    end
  end

  defp regression_beta_vector(%{regression_beta: %Nx.Tensor{} = beta}) do
    if Nx.rank(beta) != 1 do
      raise ArgumentError,
            "regression_beta must be rank 1, got shape #{inspect(Nx.shape(beta))}"
    end

    beta
    |> Nx.to_flat_list()
    |> Enum.map(&scalar_value!(&1, :regression_beta))
  end

  defp regression_beta_vector(%{regression_beta: beta}) when is_list(beta) do
    Enum.map(beta, &scalar_value!(&1, :regression_beta))
  end

  defp regression_beta_vector(_sample), do: nil

  defp inclusion_probabilities(_chains, :scalar), do: %{}

  defp inclusion_probabilities(chains, :structured) do
    gamma_vectors =
      for chain <- chains,
          sample <- chain,
          do: regression_gamma_vector(sample)

    dimensions =
      Enum.map(gamma_vectors, fn value ->
        if is_nil(value), do: nil, else: length(value)
      end)

    case Enum.uniq(dimensions) do
      [nil] ->
        %{}

      [dimension] when is_integer(dimension) ->
        draw_count = length(gamma_vectors)

        Map.new(dimension_indices(dimension), fn index ->
          included = Enum.count(gamma_vectors, &(Enum.at(&1, index) == 1))
          {index, included / draw_count}
        end)

      _ ->
        raise ArgumentError,
              "structured posterior samples must use one regression_gamma dimension"
    end
  end

  defp regression_gamma_vector(%{regression_gamma: %Nx.Tensor{} = gamma}) do
    if Nx.rank(gamma) != 1 do
      raise ArgumentError,
            "regression_gamma must be rank 1, got shape #{inspect(Nx.shape(gamma))}"
    end

    gamma |> Nx.to_flat_list() |> validate_gamma!()
  end

  defp regression_gamma_vector(%{regression_gamma: gamma}) when is_list(gamma) do
    validate_gamma!(gamma)
  end

  defp regression_gamma_vector(_sample), do: nil

  defp validate_gamma!(gamma) do
    if Enum.all?(gamma, &(&1 in [0, 1, 0.0, 1.0])) do
      Enum.map(gamma, &round/1)
    else
      raise ArgumentError, "regression_gamma values must be binary, got: #{inspect(gamma)}"
    end
  end

  defp dimension_indices(0), do: []
  defp dimension_indices(dimension), do: Enum.to_list(0..(dimension - 1))

  defp map_chains(chains, mapper) do
    Enum.map(chains, fn chain -> Enum.map(chain, mapper) end)
  end

  defp sample_scalar!(sample, key) do
    case Map.fetch(sample, key) do
      {:ok, value} -> scalar_value!(value, key)
      :error -> raise ArgumentError, "posterior sample must contain :#{key}"
    end
  end

  defp scalar_value!(%Nx.Tensor{} = value, name) do
    if Nx.rank(value) != 0 do
      raise ArgumentError, "#{name} must be scalar, got shape #{inspect(Nx.shape(value))}"
    end

    value |> Nx.to_number() |> scalar_value!(name)
  end

  defp scalar_value!(value, _name) when is_number(value), do: value * 1.0

  defp scalar_value!(value, name) when value in [:nan, :infinity, :neg_infinity] do
    raise ArgumentError, "non-finite #{name} posterior value"
  end

  defp scalar_value!(value, name) do
    raise ArgumentError, "#{name} must be numeric, got: #{inspect(value)}"
  end

  defp summarize(chains, hpd_level) do
    values = List.flatten(chains)
    count = length(values)
    mean = Enum.sum(values) / count

    sd =
      if count < 2 do
        :nan
      else
        variance = Enum.reduce(values, 0.0, fn value, acc -> acc + :math.pow(value - mean, 2) end)
        :math.sqrt(variance / (count - 1))
      end

    %{
      draw_count: count,
      mean: mean,
      sd: sd,
      hpd_interval: Diagnostics.hpd_interval(values, hpd_level)
    }
  end

  defp convergence_policy!(opts) do
    max_r_hat = Keyword.get(opts, :max_r_hat, 1.1)
    min_ess = Keyword.get(opts, :min_ess, 100.0)

    if not is_number(max_r_hat) or max_r_hat <= 0.0 do
      raise ArgumentError, "max_r_hat must be a positive number, got: #{inspect(max_r_hat)}"
    end

    if not is_number(min_ess) or min_ess < 0.0 do
      raise ArgumentError, "min_ess must be a non-negative number, got: #{inspect(min_ess)}"
    end

    %{max_r_hat: max_r_hat * 1.0, min_ess: min_ess * 1.0}
  end

  defp interpret_convergence(traces, family, policy) do
    by_parameter =
      Map.new(traces, fn {parameter, chains} ->
        {parameter, parameter_convergence(chains, policy)}
      end)

    observation_parameters = [:obs_var]

    process_parameters =
      case family do
        :scalar -> [:process_var]
        :structured -> traces |> Map.keys() |> Enum.filter(&match?({:q, _}, &1))
      end

    %{
      by_parameter: by_parameter,
      observation_variance: convergence_group(by_parameter, observation_parameters, false),
      process_variances: convergence_group(by_parameter, process_parameters, true),
      overall:
        convergence_group(
          by_parameter,
          observation_parameters ++ process_parameters ++ varying_coefficients(traces),
          false
        ),
      policy: policy
    }
  end

  defp varying_coefficients(traces) do
    for {{:regression_beta, _} = parameter, chains} <- traces,
        chains |> List.flatten() |> Enum.uniq() |> length() > 1,
        do: parameter
  end

  defp parameter_convergence(chains, policy) do
    {r_hat, ess} =
      case chains do
        [chain] -> {Diagnostics.split_r_hat(chain), Diagnostics.ess_single(chain)}
        _ -> {Diagnostics.r_hat(chains), Diagnostics.multi_chain_ess(chains)}
      end

    %{r_hat: r_hat, ess: ess, converged?: converged?(r_hat, ess, policy)}
  end

  defp convergence_group(_by_parameter, [], empty_converged?) do
    %{r_hat: :nan, ess: :nan, converged?: empty_converged?}
  end

  defp convergence_group(by_parameter, parameters, _empty_converged?) do
    diagnostics = Enum.map(parameters, &Map.fetch!(by_parameter, &1))
    r_hats = Enum.map(diagnostics, & &1.r_hat)
    ess_values = Enum.map(diagnostics, & &1.ess)

    %{
      r_hat: conservative_max(r_hats),
      ess: conservative_min(ess_values),
      converged?: Enum.all?(diagnostics, & &1.converged?)
    }
  end

  defp conservative_max(values) do
    if Enum.all?(values, &is_number/1), do: Enum.max(values), else: :nan
  end

  defp conservative_min(values) do
    if Enum.all?(values, &is_number/1), do: Enum.min(values), else: :nan
  end

  defp converged?(r_hat, ess, policy) when is_number(r_hat) and is_number(ess) do
    r_hat < policy.max_r_hat and ess > policy.min_ess
  end

  defp converged?(_r_hat, _ess, _policy), do: false
end
