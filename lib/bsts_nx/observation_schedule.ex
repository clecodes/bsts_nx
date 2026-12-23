defmodule BstsNx.ObservationSchedule do
  @moduledoc """
  A time-indexed observation schedule for a state-space model.

  New callers declare whether a schedule is static or time-varying. The
  schedule keeps its tensor representation opaque so filtering, sampling, and
  forecasting modules do not need to reinterpret observation-matrix ranks.

  Existing `ModelSpec` and Kalman-filter tensor forms remain supported as
  compatibility inputs. Prefer explicit schedules in new code so coincidental
  dimensions cannot change a matrix from static to time-varying.

  ## Examples

      static = BstsNx.ObservationSchedule.static(Nx.tensor([[1.0, 0.0]]))

      varying =
        BstsNx.ObservationSchedule.time_varying(
          Nx.tensor([[1.0, 0.0], [1.0, 0.5]])
        )

      BstsNx.ObservationSchedule.tensor(static, 2)
      BstsNx.ObservationSchedule.tensor(varying, 2)
  """

  @enforce_keys [:kind, :data]
  defstruct [:kind, :data]

  @opaque t :: %__MODULE__{
            kind: :static | :time_varying,
            data: Nx.t()
          }

  @doc """
  Creates a static observation schedule from one observation matrix.

  A rank-1 tensor is treated as one scalar-observation row.
  """
  @spec static(Nx.t()) :: t()
  def static(%Nx.Tensor{} = h) do
    matrix =
      case Nx.rank(h) do
        0 -> Nx.reshape(h, {1, 1})
        1 -> Nx.new_axis(h, 0)
        2 -> h
        rank -> raise ArgumentError, "static observation schedule does not accept rank #{rank}"
      end

    %__MODULE__{
      kind: :static,
      data: matrix
    }
  end

  @doc """
  Creates a time-varying observation schedule.

  A rank-2 tensor is interpreted as scalar-observation rows with shape
  `{steps, state_dim}`.
  """
  @spec time_varying(Nx.t() | [Nx.t()]) :: t()
  def time_varying([]) do
    raise ArgumentError, "time-varying observation schedule must be non-empty"
  end

  def time_varying([_ | _] = matrices) do
    normalized = Enum.map(matrices, &normalize_matrix!/1)
    shapes = normalized |> Enum.map(&Nx.shape/1) |> Enum.uniq()

    if length(shapes) != 1 do
      raise ArgumentError,
            "time-varying observation matrices must all have the same shape, got #{inspect(shapes)}"
    end

    normalized
    |> Nx.stack()
    |> time_varying()
  end

  def time_varying(%Nx.Tensor{} = h) do
    data =
      case Nx.rank(h) do
        1 ->
          Nx.reshape(h, {Nx.axis_size(h, 0), 1, 1})

        2 ->
          Nx.new_axis(h, 1)

        3 ->
          h

        rank ->
          raise ArgumentError, "time-varying observation schedule does not accept rank #{rank}"
      end

    %__MODULE__{
      kind: :time_varying,
      data: data
    }
  end

  @doc """
  Adapts the observation forms historically accepted by `BstsNx.ModelSpec`.

  Rank-1 tensors and single-row matrices are static. Lists and rank-2 tensors
  with one row per step are time-varying.
  """
  @spec from_model_spec(t() | Nx.t() | [Nx.t()], pos_integer()) :: t()
  def from_model_spec(%__MODULE__{} = schedule, state_dim) do
    validate_state_dim!(schedule, state_dim)
    schedule
  end

  def from_model_spec([_ | _] = matrices, state_dim) do
    matrices
    |> time_varying()
    |> validate_state_dim!(state_dim)
  end

  def from_model_spec([], _state_dim) do
    raise ArgumentError, "model specification observation schedule must be non-empty"
  end

  def from_model_spec(%Nx.Tensor{} = h, state_dim) do
    schedule =
      case Nx.rank(h) do
        1 ->
          static(h)

        2 ->
          if(Nx.axis_size(h, 0) == 1, do: static(h), else: time_varying(h))

        rank ->
          raise ArgumentError,
                "model specification observation matrix must be rank 1 or 2, got rank #{rank}"
      end

    validate_state_dim!(schedule, state_dim)
  end

  @spec from_model_spec(t() | Nx.t() | [Nx.t()], non_neg_integer(), pos_integer()) :: t()
  def from_model_spec(%Nx.Tensor{} = h, steps, state_dim) do
    if Nx.rank(h) == 2 and Nx.axis_size(h, 0) not in [1, steps] do
      raise ArgumentError,
            "rank-2 model specification observation matrix must have a singleton axis " <>
              "for a static schedule or one row per step, got shape #{inspect(Nx.shape(h))}"
    end

    h
    |> from_model_spec(state_dim)
    |> validate_model_spec_schedule!(steps, state_dim)
  end

  def from_model_spec(h, steps, state_dim) do
    h
    |> from_model_spec(state_dim)
    |> validate_model_spec_schedule!(steps, state_dim)
  end

  @doc false
  @spec from_component(t() | Nx.t() | [Nx.t()], pos_integer()) :: t()
  def from_component(%Nx.Tensor{} = h, 1) do
    if Nx.rank(h) == 0, do: static(h), else: from_model_spec(h, 1)
  end

  def from_component([_ | _] = rows, 1) do
    rows
    |> Enum.map(fn
      %Nx.Tensor{shape: {}} = row -> Nx.reshape(row, {1, 1})
      row -> row
    end)
    |> from_model_spec(1)
  end

  def from_component(h, state_dim), do: from_model_spec(h, state_dim)

  @doc false
  @spec from_kalman_filter(t() | number() | Nx.t() | list(), pos_integer(), pos_integer()) ::
          t()
  def from_kalman_filter(h, steps, observation_dim)

  def from_kalman_filter(%__MODULE__{} = schedule, steps, observation_dim) do
    schedule
    |> validate_observation_dim!(observation_dim)
    |> validate_coverage!(steps)
  end

  def from_kalman_filter(h, _steps, observation_dim) when is_number(h) do
    h
    |> Nx.tensor()
    |> static()
    |> validate_observation_dim!(observation_dim)
  end

  def from_kalman_filter(h, steps, observation_dim) when is_list(h) do
    if length(h) != steps do
      raise ArgumentError, "observation matrix length must match observations length"
    end

    h
    |> Enum.map(&legacy_matrix!/1)
    |> time_varying()
    |> validate_observation_dim!(observation_dim)
  end

  def from_kalman_filter(%Nx.Tensor{} = h, steps, observation_dim) do
    schedule =
      case Nx.rank(h) do
        0 ->
          static(h)

        1 ->
          if observation_dim != 1 do
            raise ArgumentError,
                  "rank-1 observation matrix h implies scalar observations, " <>
                    "got observation dimension #{observation_dim}"
          end

          if Nx.axis_size(h, 0) != steps do
            raise ArgumentError, "observation matrix length must match observations length"
          end

          time_varying(h)

        2 ->
          kalman_rank_two_schedule!(h, steps, observation_dim)

        3 ->
          if Nx.axis_size(h, 0) != steps do
            raise ArgumentError,
                  "observation matrix H with rank 3 and first axis #{Nx.axis_size(h, 0)} " <>
                    "is ambiguous for #{steps} observations; ensure the first axis equals " <>
                    "the number of observations"
          end

          time_varying(h)

        rank ->
          raise ArgumentError,
                "observation matrix H must have rank at most 3, got rank #{rank}"
      end

    validate_observation_dim!(schedule, observation_dim)
  end

  def from_kalman_filter(_h, _steps, _observation_dim) do
    raise ArgumentError, "invalid h: must be number, list or Nx tensor"
  end

  # Per-step observation matrices for the eager filter.
  #
  # A `nil` observation dimension means every observation is missing, so there
  # is nothing to check the row count against. Legacy lists are not stacked:
  # each entry keeps its own dtype. A legacy scalar H broadcasts over a
  # multivariate observation, so it is not turned into a `{1, 1}` matrix.
  @doc false
  @spec kalman_filter_matrices(
          t() | number() | Nx.t() | list(),
          pos_integer(),
          pos_integer() | nil,
          pos_integer()
        ) :: [Nx.t()]
  def kalman_filter_matrices(%__MODULE__{} = schedule, steps, observation_dim, state_dim) do
    schedule
    |> validate_state_dim!(state_dim)
    |> from_kalman_filter(steps, observation_dim || observation_dim(schedule))
    |> matrices(steps)
  end

  def kalman_filter_matrices(h, steps, _observation_dim, _state_dim) when is_number(h) do
    List.duplicate(Nx.tensor(h), steps)
  end

  def kalman_filter_matrices(%Nx.Tensor{shape: {}} = h, steps, _observation_dim, _state_dim) do
    List.duplicate(h, steps)
  end

  def kalman_filter_matrices([_ | _] = h, steps, observation_dim, _state_dim) do
    if length(h) != steps do
      raise ArgumentError, "observation matrix length must match observations length"
    end

    matrices = Enum.map(h, &legacy_matrix!/1)
    shapes = matrices |> Enum.map(&Nx.shape/1) |> Enum.uniq()

    case shapes do
      [{rows, _state_dim}] when is_nil(observation_dim) or rows == observation_dim ->
        matrices

      [{rows, _state_dim}] ->
        raise ArgumentError,
              "observation schedule observation dimension must be #{observation_dim}, got #{rows}"

      _ ->
        raise ArgumentError,
              "time-varying observation matrices must all have the same shape, got #{inspect(shapes)}"
    end
  end

  def kalman_filter_matrices(%Nx.Tensor{} = h, steps, nil, _state_dim) do
    observation_dim = if Nx.rank(h) == 3, do: Nx.axis_size(h, 1), else: 1
    h |> from_kalman_filter(steps, observation_dim) |> matrices(steps)
  end

  def kalman_filter_matrices(h, steps, observation_dim, _state_dim) do
    h |> from_kalman_filter(steps, observation_dim || 1) |> matrices(steps)
  end

  @doc false
  @spec from_filter_defn(t() | number() | Nx.t(), non_neg_integer()) :: t()
  def from_filter_defn(%__MODULE__{} = schedule, steps) do
    schedule
    |> validate_state_dim!(1)
    |> validate_observation_dim!(1)
    |> validate_coverage!(steps)
  end

  def from_filter_defn(h, _steps) when is_number(h) do
    h |> Nx.tensor() |> static()
  end

  def from_filter_defn(%Nx.Tensor{} = h, steps) do
    case Nx.rank(h) do
      0 ->
        static(h)

      1 ->
        if Nx.axis_size(h, 0) == steps do
          time_varying(h)
        else
          invalid_filter_defn_h!(steps)
        end

      2 ->
        if Nx.shape(h) == {steps, 1} do
          time_varying(h)
        else
          invalid_filter_defn_h!(steps)
        end

      _ ->
        invalid_filter_defn_h!(steps)
    end
  end

  def from_filter_defn(_h, steps) do
    invalid_filter_defn_h!(steps)
  end

  defp invalid_filter_defn_h!(steps) do
    raise ArgumentError,
          "h must be scalar, rank-1 length #{steps}, or rank-2 shape {#{steps}, 1} " <>
            "for filter_defn/7"
  end

  @doc false
  @spec from_filter_defn_multi(t() | number() | Nx.t() | list(), non_neg_integer(), pos_integer()) ::
          t()
  def from_filter_defn_multi(%__MODULE__{} = schedule, steps, state_dim) do
    schedule
    |> validate_state_dim!(state_dim)
    |> validate_observation_dim!(1)
    |> validate_coverage!(steps)
  end

  def from_filter_defn_multi(h, _steps, state_dim) when is_number(h) do
    if state_dim != 1 do
      raise ArgumentError,
            "scalar h is only valid for one-dimensional state, got state dimension #{state_dim}"
    end

    h |> Nx.tensor() |> static()
  end

  def from_filter_defn_multi(%Nx.Tensor{} = h, steps, state_dim) do
    filter_defn_multi_tensor!(h, steps, state_dim)
  end

  def from_filter_defn_multi(h, steps, state_dim) when is_list(h) do
    h_tensor = Nx.tensor(h)

    cond do
      Nx.rank(h_tensor) == 1 and Nx.axis_size(h_tensor, 0) == state_dim ->
        static(h_tensor)

      Nx.rank(h_tensor) == 2 and Nx.shape(h_tensor) == {steps, state_dim} ->
        time_varying(h_tensor)

      true ->
        raise ArgumentError,
              "list h must normalize to shape {#{state_dim}} or {#{steps}, #{state_dim}} " <>
                "for filter_defn_multi/7"
    end
  end

  @doc false
  @spec from_forward(t() | [Nx.t()] | Nx.t()) :: t()
  def from_forward(%__MODULE__{kind: :static}) do
    raise ArgumentError,
          "forward observation schedule must be time-varying so it declares the forecast length"
  end

  def from_forward(%__MODULE__{kind: :time_varying} = schedule) do
    validate_observation_dim!(schedule, 1)
  end

  def from_forward([]) do
    raise ArgumentError, "forward observation schedule must be non-empty"
  end

  def from_forward(h_steps) when is_list(h_steps) do
    h_steps
    |> Enum.map(&legacy_matrix!/1)
    |> time_varying()
    |> validate_observation_dim!(1)
  end

  def from_forward(%Nx.Tensor{} = h_steps) do
    schedule =
      case Nx.rank(h_steps) do
        1 ->
          h_steps |> legacy_matrix!() |> List.wrap() |> time_varying()

        2 ->
          time_varying(h_steps)

        3 ->
          if Nx.axis_size(h_steps, 1) == 1 do
            time_varying(h_steps)
          else
            raise ArgumentError,
                  "h_steps rank-3 tensor must have shape {steps, 1, state_dim}, " <>
                    "got #{inspect(Nx.shape(h_steps))}"
          end

        rank ->
          raise ArgumentError, "h_steps must be rank 1, 2, or 3, got rank #{rank}"
      end

    validate_observation_dim!(schedule, 1)
  end

  @doc false
  @spec from_structured_filter(t() | number() | Nx.t() | list(), non_neg_integer(), pos_integer()) ::
          t()
  def from_structured_filter(%__MODULE__{} = schedule, steps, state_dim) do
    schedule
    |> validate_state_dim!(state_dim)
    |> validate_observation_dim!(1)
    |> validate_coverage!(steps)
  end

  def from_structured_filter([single], _steps, state_dim) do
    single
    |> legacy_matrix!()
    |> static()
    |> validate_state_dim!(state_dim)
    |> validate_observation_dim!(1)
  end

  def from_structured_filter(h, steps, state_dim) when is_list(h) do
    if length(h) != steps do
      raise ArgumentError,
            "structured model H covers #{length(h)} steps, but observations require #{steps}"
    end

    h
    |> Enum.map(&legacy_matrix!/1)
    |> time_varying()
    |> validate_state_dim!(state_dim)
    |> validate_observation_dim!(1)
  end

  def from_structured_filter(h, _steps, state_dim) when is_number(h) and state_dim == 1 do
    h |> Nx.tensor() |> static()
  end

  def from_structured_filter(%Nx.Tensor{} = h, steps, state_dim) do
    schedule =
      cond do
        Nx.rank(h) == 0 and state_dim == 1 ->
          static(h)

        Nx.rank(h) == 1 and Nx.axis_size(h, 0) == state_dim ->
          static(h)

        Nx.rank(h) == 2 and Nx.shape(h) == {1, state_dim} ->
          static(h)

        Nx.rank(h) == 2 and Nx.shape(h) == {steps, state_dim} ->
          time_varying(h)

        Nx.rank(h) == 3 and Nx.shape(h) == {steps, 1, state_dim} ->
          time_varying(h)

        true ->
          raise ArgumentError,
                "h must be shape {#{state_dim}}, {1, #{state_dim}}, or {#{steps}, #{state_dim}} " <>
                  "for structured filter, got: #{inspect(Nx.shape(h))}"
      end

    schedule
  end

  @doc """
  Returns the tensor-or-list representation used by existing `ModelSpec.h` callers.
  """
  @spec to_model_spec(t()) :: Nx.t() | [Nx.t()]
  def to_model_spec(%__MODULE__{kind: :static, data: data}), do: data

  def to_model_spec(%__MODULE__{kind: :time_varying, data: data} = schedule) do
    matrices(schedule, Nx.axis_size(data, 0))
  end

  @doc """
  Returns the canonical `{steps, observation_dim, state_dim}` tensor.

  `steps` must be positive: Nx has no zero-length tensors.
  """
  @spec tensor(t(), pos_integer()) :: Nx.t()
  def tensor(%__MODULE__{}, 0), do: raise_zero_steps!()

  def tensor(%__MODULE__{kind: :static, data: matrix}, steps)
      when is_integer(steps) and steps >= 0 do
    {observation_dim, state_dim} = Nx.shape(matrix)
    Nx.broadcast(matrix, {steps, observation_dim, state_dim})
  end

  def tensor(%__MODULE__{kind: :time_varying, data: data}, requested)
      when is_integer(requested) and requested >= 0 do
    available = Nx.axis_size(data, 0)

    if available != requested do
      raise ArgumentError,
            "time-varying observation schedule covers #{available} steps, requested #{requested}"
    end

    data
  end

  @doc """
  Returns the observation matrix for each of `steps` time steps.

  A static schedule returns `[]` for zero steps.
  """
  @spec matrices(t(), non_neg_integer()) :: [Nx.t()]
  def matrices(%__MODULE__{kind: :static}, 0), do: []

  def matrices(%__MODULE__{} = schedule, steps) do
    schedule
    |> tensor(steps)
    |> Nx.to_batched(1)
    |> Enum.map(&Nx.squeeze(&1, axes: [0]))
  end

  @doc "Returns the latent-state dimension consumed by each observation matrix."
  @spec state_dim(t()) :: pos_integer()
  def state_dim(%__MODULE__{data: data}), do: Nx.axis_size(data, Nx.rank(data) - 1)

  @doc "Returns whether the schedule is static or time-varying."
  @spec kind(t()) :: :static | :time_varying
  def kind(%__MODULE__{kind: kind}), do: kind

  @doc "Returns finite coverage for a time-varying schedule, or `:unbounded` for a static one."
  @spec steps(t()) :: non_neg_integer() | :unbounded
  def steps(%__MODULE__{kind: :static}), do: :unbounded
  def steps(%__MODULE__{kind: :time_varying, data: data}), do: Nx.axis_size(data, 0)

  @doc "Returns the number of values observed at each step."
  @spec observation_dim(t()) :: pos_integer()
  def observation_dim(%__MODULE__{kind: :static, data: data}), do: Nx.axis_size(data, 0)
  def observation_dim(%__MODULE__{kind: :time_varying, data: data}), do: Nx.axis_size(data, 1)

  @doc """
  Composes two schedules by concatenating their latent-state mappings.
  """
  @spec compose(t(), t()) :: t()
  def compose(%__MODULE__{} = left, %__MODULE__{} = right) do
    left_observation_dim = observation_dim(left)
    right_observation_dim = observation_dim(right)

    if left_observation_dim != right_observation_dim do
      raise ArgumentError,
            "observation schedules must have the same observation dimension, " <>
              "got #{left_observation_dim} and #{right_observation_dim}"
    end

    do_compose(left, right)
  end

  defp do_compose(
         %__MODULE__{kind: :static, data: left},
         %__MODULE__{kind: :static, data: right}
       ) do
    static(Nx.concatenate([left, right], axis: 1))
  end

  defp do_compose(
         %__MODULE__{kind: :static} = left,
         %__MODULE__{kind: :time_varying, data: right}
       ) do
    steps = Nx.axis_size(right, 0)
    time_varying(Nx.concatenate([tensor(left, steps), right], axis: 2))
  end

  defp do_compose(
         %__MODULE__{kind: :time_varying, data: left},
         %__MODULE__{kind: :static} = right
       ) do
    steps = Nx.axis_size(left, 0)
    time_varying(Nx.concatenate([left, tensor(right, steps)], axis: 2))
  end

  defp do_compose(
         %__MODULE__{kind: :time_varying, data: left},
         %__MODULE__{kind: :time_varying, data: right}
       ) do
    left_steps = Nx.axis_size(left, 0)
    right_steps = Nx.axis_size(right, 0)

    if left_steps != right_steps do
      raise ArgumentError,
            "time-varying observation schedules must cover the same number of steps, " <>
              "got #{left_steps} and #{right_steps}"
    end

    time_varying(Nx.concatenate([left, right], axis: 2))
  end

  @doc """
  Builds a future schedule by repeating the last time-varying matrix.

  Static schedules already cover any future length and are returned unchanged.
  A time-varying schedule needs a positive `count`.
  """
  @spec repeat_last(t(), non_neg_integer()) :: t()
  def repeat_last(%__MODULE__{kind: :static} = schedule, count)
      when is_integer(count) and count >= 0 do
    schedule
  end

  def repeat_last(%__MODULE__{kind: :time_varying}, 0), do: raise_zero_steps!()

  def repeat_last(%__MODULE__{kind: :time_varying, data: data}, count)
      when is_integer(count) and count >= 0 do
    available = Nx.axis_size(data, 0)

    if available == 0 do
      raise ArgumentError, "cannot repeat the last matrix of an empty observation schedule"
    end

    {_, observation_dim, state_dim} = Nx.shape(data)

    data
    |> Nx.slice_along_axis(available - 1, 1, axis: 0)
    |> Nx.squeeze(axes: [0])
    |> Nx.broadcast({count, observation_dim, state_dim})
    |> time_varying()
  end

  @doc """
  Selects `count` steps beginning at the zero-based `start` offset.

  A time-varying schedule needs a positive `count`.
  """
  @spec slice(t(), non_neg_integer(), non_neg_integer()) :: t()
  def slice(%__MODULE__{kind: :static} = schedule, start, count)
      when is_integer(start) and start >= 0 and is_integer(count) and count >= 0 do
    schedule
  end

  def slice(%__MODULE__{kind: :time_varying}, _start, 0), do: raise_zero_steps!()

  def slice(%__MODULE__{kind: :time_varying, data: data}, start, count)
      when is_integer(start) and start >= 0 and is_integer(count) and count >= 0 do
    available = Nx.axis_size(data, 0)

    if start + count > available do
      raise ArgumentError,
            "time-varying observation schedule covers #{available} steps, " <>
              "requested range [#{start}, #{start + count})"
    end

    data
    |> Nx.slice_along_axis(start, count, axis: 0)
    |> time_varying()
  end

  defp raise_zero_steps! do
    raise ArgumentError, "an observation schedule must cover at least one step"
  end

  defp validate_model_spec_schedule!(schedule, steps, state_dim) do
    validate_state_dim!(schedule, state_dim)
    tensor(schedule, steps)
    schedule
  end

  defp validate_state_dim!(schedule, expected) do
    actual = state_dim(schedule)

    if actual != expected do
      raise ArgumentError,
            "observation schedule state dimension must be #{expected}, got #{actual}"
    end

    schedule
  end

  defp validate_observation_dim!(schedule, expected) do
    actual = observation_dim(schedule)

    if actual != expected do
      raise ArgumentError,
            "observation schedule observation dimension must be #{expected}, got #{actual}"
    end

    schedule
  end

  defp validate_coverage!(%__MODULE__{kind: :static} = schedule, _steps), do: schedule

  defp validate_coverage!(%__MODULE__{} = schedule, expected) do
    actual = steps(schedule)

    if actual != expected do
      raise ArgumentError,
            "time-varying observation schedule covers #{actual} steps, requested #{expected}"
    end

    schedule
  end

  defp kalman_rank_two_schedule!(h, steps, observation_dim) do
    rows = Nx.axis_size(h, 0)

    cond do
      observation_dim == 1 and rows == steps ->
        time_varying(h)

      observation_dim == 1 and rows == 1 ->
        static(h)

      observation_dim == 1 ->
        raise ArgumentError,
              "rank-2 observation matrix with #{rows} rows is ambiguous for " <>
                "#{steps} scalar observations; pass a {1, n} row for a static H " <>
                "or a {#{steps}, n} matrix for time-varying H"

      rows == observation_dim ->
        static(h)

      true ->
        raise ArgumentError,
              "static observation matrix row count #{rows} must match observation dimension " <>
                "#{observation_dim}"
    end
  end

  defp filter_defn_multi_tensor!(h, steps, state_dim) do
    cond do
      Nx.rank(h) == 0 and state_dim == 1 ->
        static(h)

      Nx.rank(h) == 1 and Nx.axis_size(h, 0) == state_dim ->
        static(h)

      Nx.rank(h) == 2 and Nx.shape(h) == {1, state_dim} ->
        static(h)

      Nx.rank(h) == 2 and Nx.shape(h) == {steps, state_dim} ->
        time_varying(h)

      Nx.rank(h) == 3 and Nx.shape(h) == {steps, 1, state_dim} ->
        time_varying(h)

      true ->
        raise ArgumentError,
              "h must be shape {#{state_dim}}, {1, #{state_dim}}, or {#{steps}, #{state_dim}} " <>
                "for filter_defn_multi/7, got: #{inspect(Nx.shape(h))}"
    end
  end

  defp legacy_matrix!(value) when is_number(value) do
    value |> Nx.tensor() |> Nx.reshape({1, 1})
  end

  defp legacy_matrix!(%Nx.Tensor{} = value) do
    case Nx.rank(value) do
      0 ->
        Nx.reshape(value, {1, 1})

      1 ->
        Nx.new_axis(value, 0)

      2 ->
        value

      rank ->
        raise ArgumentError, "observation matrix entries must have rank at most 2, got #{rank}"
    end
  end

  defp legacy_matrix!(value) when is_list(value) do
    value |> Nx.tensor() |> legacy_matrix!()
  end

  defp legacy_matrix!(value) do
    raise ArgumentError, "invalid observation matrix entry: #{inspect(value)}"
  end

  defp normalize_matrix!(%Nx.Tensor{} = matrix) do
    case Nx.rank(matrix) do
      1 ->
        Nx.new_axis(matrix, 0)

      2 ->
        matrix

      rank ->
        raise ArgumentError,
              "time-varying observation matrix must have rank 1 or 2, got rank #{rank}"
    end
  end

  defp normalize_matrix!(matrix) do
    raise ArgumentError,
          "time-varying observation matrix must be an Nx tensor, got #{inspect(matrix)}"
  end
end
