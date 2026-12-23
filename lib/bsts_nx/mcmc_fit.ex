defmodule BstsNx.McmcFit do
  @moduledoc false

  alias BstsNx.GibbsSampler
  alias BstsNx.ModelBuilder
  alias BstsNx.ModelSpec

  @enforce_keys [:observations, :posterior_samples, :method, :spec]
  defstruct @enforce_keys

  @type method :: :scalar | :structured
  @type model :: :auto | :scalar | ModelSpec.t()

  @type t :: %__MODULE__{
          observations: [float() | :nan],
          posterior_samples: [map()],
          method: method(),
          spec: ModelSpec.t() | nil
        }

  @spec run([number() | nil | atom() | Nx.t()] | Nx.t(), model(), keyword()) :: t()
  def run(observations, model, opts \\ []) do
    validate_observation_presence!(observations)
    num_samples = validate_num_samples!(opts)
    observations = normalize_observations!(observations)
    {spec, method} = resolve_model!(observations, model, opts)
    {burn_in, thin} = sampler_controls(opts, num_samples)

    sampler_opts = sampler_opts(opts, method, burn_in, thin)

    posterior_samples =
      case method do
        :scalar ->
          GibbsSampler.sample(
            observations,
            num_samples,
            Keyword.get(opts, :initial_state, ModelBuilder.first_obs(observations)),
            Keyword.get(opts, :initial_cov, 1.0),
            Keyword.get(opts, :process_var, 1.0),
            Keyword.get(opts, :obs_var, 1.0),
            sampler_opts
          )

        :structured ->
          GibbsSampler.sample_structured(observations, spec, num_samples, sampler_opts)
      end

    %__MODULE__{
      observations: observations,
      posterior_samples: posterior_samples,
      method: method,
      spec: spec
    }
  end

  @doc false
  @spec validate_num_samples!(keyword()) :: pos_integer()
  def validate_num_samples!(opts) do
    positive_integer!(Keyword.get(opts, :num_samples, 200), :num_samples)
  end

  @doc false
  @spec validate_burn_in!(term()) :: non_neg_integer()
  def validate_burn_in!(burn_in) do
    non_negative_integer!(burn_in, :burn_in)
  end

  defp sampler_controls(opts, num_samples) do
    {Keyword.get(opts, :burn_in, div(num_samples, 2)), Keyword.get(opts, :thin, 1)}
  end

  defp validate_observation_presence!([]) do
    raise ArgumentError, "observations must be non-empty"
  end

  defp validate_observation_presence!(_observations), do: :ok

  defp normalize_observations!([]) do
    raise ArgumentError, "observations must be non-empty"
  end

  defp normalize_observations!(observations) when is_list(observations) do
    ModelBuilder.coerce_obs(observations)
  end

  defp normalize_observations!(%Nx.Tensor{} = observations) do
    if Nx.rank(observations) != 1 do
      raise ArgumentError,
            "observations must be a rank-1 tensor, got shape #{inspect(Nx.shape(observations))}"
    end

    observations
    |> Nx.to_flat_list()
    |> normalize_observations!()
  end

  defp normalize_observations!(observations) do
    raise ArgumentError, "observations must be a list, got: #{inspect(observations)}"
  end

  defp resolve_model!(observations, :auto, opts) do
    ModelBuilder.build_spec(observations, opts)
  end

  defp resolve_model!(_observations, :scalar, _opts), do: {nil, :scalar}
  defp resolve_model!(_observations, %ModelSpec{} = spec, _opts), do: {spec, :structured}

  defp resolve_model!(_observations, model, _opts) do
    raise ArgumentError,
          "model must be :auto, :scalar, or a BstsNx.ModelSpec, got: #{inspect(model)}"
  end

  defp sampler_opts(opts, :scalar, burn_in, thin) do
    opts
    |> Keyword.take([:seed, :key, :fused, :retain, :prior_shape, :prior_scale])
    |> Keyword.put(:burn_in, burn_in)
    |> Keyword.put(:thin, thin)
  end

  defp sampler_opts(opts, :structured, burn_in, thin) do
    opts
    |> Keyword.take([:seed, :key, :fused, :retain])
    |> Keyword.put(:burn_in, burn_in)
    |> Keyword.put(:thin, thin)
  end

  defp positive_integer!(value, _name) when is_integer(value) and value > 0, do: value

  defp positive_integer!(value, name) do
    raise ArgumentError, "#{name} must be a positive integer, got: #{inspect(value)}"
  end

  defp non_negative_integer!(value, _name) when is_integer(value) and value >= 0, do: value

  defp non_negative_integer!(value, name) do
    raise ArgumentError, "#{name} must be a non-negative integer, got: #{inspect(value)}"
  end
end
