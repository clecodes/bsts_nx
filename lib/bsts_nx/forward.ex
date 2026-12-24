defmodule BstsNx.Forward do
  @moduledoc """
  Shared forward simulation and projection helpers for BSTS workflows.

  The high-level forecast, causal-impact, anomaly, demand, and operational
  modules keep their public APIs. This module centralizes the mechanics they
  share: deterministic key splitting, f64 tensor normalization, stochastic
  scalar/structured trajectories, and fixed-variance moment projection.
  """

  import Nx.Defn

  alias BstsNx.{ObservationSchedule, Utils}

  @type sample :: map()

  @doc """
  Splits one PRNG key into independent state/process and observation keys.
  """
  @spec split_noise_keys(Nx.t()) :: {Nx.t(), Nx.t()}
  def split_noise_keys(key) do
    keys = Nx.Random.split(key, parts: 2)
    {Utils.split_key_at(keys, 0), Utils.split_key_at(keys, 1)}
  end

  @doc """
  Simulates a scalar random-walk observation trajectory.

  `:gap_steps` advances the latent state before returning the requested post
  observations, matching causal-impact forecast timing.
  """
  @spec scalar_trajectory(
          number() | Nx.t(),
          number() | Nx.t(),
          number() | Nx.t(),
          non_neg_integer(),
          Nx.t(),
          keyword()
        ) ::
          [float()]
  def scalar_trajectory(initial_state, process_var, obs_var, steps, key, opts \\ []) do
    steps = non_negative_integer!(steps, :steps)

    if steps == 0 do
      []
    else
      gap_steps = non_negative_integer!(Keyword.get(opts, :gap_steps, 0), :gap_steps)
      total_steps = gap_steps + steps
      {key_process, key_obs} = split_noise_keys(key)
      sd_process = :math.sqrt(clamped_variance_number(process_var))
      sd_obs = :math.sqrt(clamped_variance_number(obs_var))

      {z_process, _} = Nx.Random.normal(key_process, 0.0, 1.0, shape: {total_steps})
      {z_obs, _} = Nx.Random.normal(key_obs, 0.0, 1.0, shape: {steps})

      process_noise =
        z_process
        |> Nx.as_type({:f, 64})
        |> Nx.multiply(Nx.tensor(sd_process, type: {:f, 64}))

      states =
        initial_state
        |> scalar_tensor()
        |> Nx.add(Nx.cumulative_sum(process_noise))

      post_states = Nx.slice_along_axis(states, gap_steps, steps, axis: 0)

      obs_noise =
        z_obs
        |> Nx.as_type({:f, 64})
        |> Nx.multiply(Nx.tensor(sd_obs, type: {:f, 64}))

      post_states
      |> Nx.add(obs_noise)
      |> Nx.to_flat_list()
    end
  end

  @doc """
  Simulates a structured state-space observation trajectory.

  `h_steps` may be an explicit finite `BstsNx.ObservationSchedule`, a list of
  observation rows, or a stacked tensor whose first axis is time. Each returned
  value corresponds to one post-period H row.
  """
  @spec structured_trajectory(
          Nx.t(),
          Nx.t(),
          [Nx.t()] | Nx.t() | ObservationSchedule.t(),
          Nx.t(),
          number() | Nx.t(),
          Nx.t(),
          keyword()
        ) ::
          [float()]
  def structured_trajectory(final_state, f, h_steps, q_matrix, obs_var, key, opts \\ [])

  def structured_trajectory(_final_state, _f, [], _q_matrix, _obs_var, _key, _opts), do: []

  def structured_trajectory(final_state, f, h_steps, q_matrix, obs_var, key, opts) do
    gap_steps = non_negative_integer!(Keyword.get(opts, :gap_steps, 0), :gap_steps)

    schedule = ObservationSchedule.from_forward(h_steps)
    n_steps = ObservationSchedule.steps(schedule)

    h_tensor =
      schedule
      |> ObservationSchedule.tensor(n_steps)
      |> Nx.squeeze(axes: [1])
      |> Nx.as_type({:f, 64})

    if n_steps == 0 do
      []
    else
      f_t = Nx.as_type(f, {:f, 64})
      state_dim = Nx.axis_size(f_t, 0)
      total_steps = gap_steps + n_steps
      {key_state, key_obs} = split_noise_keys(key)

      {z_state, _} = Nx.Random.normal(key_state, 0.0, 1.0, shape: {total_steps, state_dim})
      {z_obs, _} = Nx.Random.normal(key_obs, 0.0, 1.0, shape: {n_steps})

      final_state
      |> Nx.flatten()
      |> Nx.as_type({:f, 64})
      |> structured_trajectory_defn(
        f_t,
        h_tensor,
        Nx.as_type(q_matrix, {:f, 64}),
        Nx.tensor(clamped_variance_number(obs_var), type: {:f, 64}),
        Nx.as_type(z_state, {:f, 64}),
        Nx.as_type(z_obs, {:f, 64}),
        Nx.tensor(gap_steps, type: {:s, 64})
      )
      |> Nx.to_flat_list()
    end
  end

  @doc """
  Simulates scalar forecast trajectories for all posterior samples.
  """
  @spec posterior_scalar_trajectories([sample()], non_neg_integer(), Nx.t()) :: [[float()]]
  def posterior_scalar_trajectories(samples, horizon, base_key) do
    scalar_trajectories_for_samples(samples, horizon, base_key)
  end

  @doc """
  Simulates structured forecast trajectories for all posterior samples.
  """
  @spec posterior_structured_trajectories(
          [sample()],
          map(),
          [Nx.t()] | Nx.t() | ObservationSchedule.t(),
          Nx.t()
        ) :: [[float()]]
  def posterior_structured_trajectories(samples, _spec, [], _base_key) do
    List.duplicate([], length(samples))
  end

  def posterior_structured_trajectories(samples, spec, h_steps, base_key) do
    structured_trajectories_for_samples(samples, spec.f, h_steps, base_key)
  end

  @doc """
  Batched scalar simulation over posterior samples.

  Sample `i` uses `Nx.Random.split(base_key, parts: n)[i]`, exactly as the
  per-sample `scalar_trajectory/6` path, so draws are identical. Returns one
  list of floats per sample. Options: `:gap_steps`.
  """
  @spec scalar_trajectories_for_samples([sample()], non_neg_integer(), Nx.t(), keyword()) ::
          [[float()]]
  def scalar_trajectories_for_samples(samples, steps, base_key, opts \\ []) do
    steps = non_negative_integer!(steps, :steps)
    gap_steps = non_negative_integer!(Keyword.get(opts, :gap_steps, 0), :gap_steps)

    cond do
      samples == [] ->
        []

      steps == 0 ->
        List.duplicate([], length(samples))

      true ->
        keys = Nx.Random.split(base_key, parts: length(samples))

        initial_states =
          samples |> Enum.map(&scalar_tensor(List.last(&1.states))) |> Nx.stack()

        process_vars = stack_scalars(samples, :process_var)
        obs_vars = stack_scalars(samples, :obs_var)

        in_batches([initial_states, process_vars, obs_vars, keys], fn [x, q, r, k] ->
          scalar_trajectories_batch(x, q, r, k, steps, gap_steps: gap_steps)
        end)
    end
  end

  @doc """
  Batched scalar trajectories as an `{n, steps}` f64 tensor.

  `initial_states`, `process_vars` and `obs_vars` are `{n}` tensors and `keys`
  is an `{n, 2}` stack of per-sample PRNG keys. Variances are clamped at zero.
  """
  @spec scalar_trajectories_batch(Nx.t(), Nx.t(), Nx.t(), Nx.t(), pos_integer(), keyword()) ::
          Nx.t()
  def scalar_trajectories_batch(initial_states, process_vars, obs_vars, keys, steps, opts \\ []) do
    gap_steps = non_negative_integer!(Keyword.get(opts, :gap_steps, 0), :gap_steps)

    scalar_trajectories_defn(
      Nx.as_type(initial_states, {:f, 64}),
      Nx.as_type(process_vars, {:f, 64}),
      Nx.as_type(obs_vars, {:f, 64}),
      keys,
      gap_steps: gap_steps,
      steps: steps
    )
  end

  @doc """
  Batched structured simulation over posterior samples.

  Sample `i` uses `Nx.Random.split(base_key, parts: n)[i]`, matching the
  per-sample `structured_trajectory/7` path. Options: `:gap_steps`.
  """
  @spec structured_trajectories_for_samples(
          [sample()],
          Nx.t(),
          [Nx.t()] | Nx.t() | ObservationSchedule.t(),
          Nx.t(),
          keyword()
        ) :: [[float()]]
  def structured_trajectories_for_samples(samples, f, h_steps, base_key, opts \\ []) do
    gap_steps = non_negative_integer!(Keyword.get(opts, :gap_steps, 0), :gap_steps)

    if samples == [] do
      []
    else
      h_tensor = if h_steps == [], do: nil, else: h_steps_tensor(h_steps)
      n_steps = if h_tensor, do: Nx.axis_size(h_tensor, 0), else: 0

      if n_steps == 0 do
        List.duplicate([], length(samples))
      else
        keys = Nx.Random.split(base_key, parts: length(samples))

        final_states =
          samples
          |> Enum.map(&(&1.states |> List.last() |> Nx.flatten() |> Nx.as_type({:f, 64})))
          |> Nx.stack()

        q_matrices =
          samples
          |> Enum.map(&Nx.as_type(Map.fetch!(&1, :q_matrix), {:f, 64}))
          |> Nx.stack()

        obs_vars = stack_scalars(samples, :obs_var)

        in_batches([final_states, q_matrices, obs_vars, keys], fn [x, q, r, k] ->
          structured_trajectories_batch(x, f, h_tensor, q, r, k, gap_steps: gap_steps)
        end)
      end
    end
  end

  @doc """
  Batched structured trajectories as an `{n, steps}` f64 tensor.

  `final_states` is `{n, d}`, `q_matrices` `{n, d, d}`, `obs_vars` `{n}`,
  `keys` `{n, 2}`; `f` and the `{steps, d}` H schedule are shared.
  """
  @spec structured_trajectories_batch(
          Nx.t(),
          Nx.t(),
          Nx.t(),
          Nx.t(),
          Nx.t(),
          Nx.t(),
          keyword()
        ) :: Nx.t()
  def structured_trajectories_batch(
        final_states,
        f,
        h_tensor,
        q_matrices,
        obs_vars,
        keys,
        opts \\ []
      ) do
    gap_steps = non_negative_integer!(Keyword.get(opts, :gap_steps, 0), :gap_steps)

    structured_trajectories_defn(
      Nx.as_type(final_states, {:f, 64}),
      Nx.as_type(f, {:f, 64}),
      Nx.as_type(h_tensor, {:f, 64}),
      Nx.as_type(q_matrices, {:f, 64}),
      Nx.as_type(obs_vars, {:f, 64}),
      keys,
      gap_steps: gap_steps
    )
  end

  @doc """
  Projects scalar posterior samples into predictive means and standard deviations.
  """
  @spec scalar_moments_from_samples([sample()], non_neg_integer()) :: {[float()], [float()]}
  def scalar_moments_from_samples(samples, horizon) do
    horizon = non_negative_integer!(horizon, :horizon)

    if horizon == 0 do
      {[], []}
    else
      samples
      |> Enum.map(fn sample ->
        level = sample.states |> List.last() |> scalar_number()
        q = clamped_variance_number(Map.fetch!(sample, :process_var))
        r = clamped_variance_number(Map.fetch!(sample, :obs_var))

        vars =
          Enum.map(1..horizon, fn step ->
            max(step * q + r, 1.0e-12)
          end)

        %{means: List.duplicate(level, horizon), vars: vars}
      end)
      |> aggregate_prediction_moments()
    end
  end

  @doc """
  Projects structured posterior samples into predictive means and standard deviations.

  Each draw starts with zero conditional covariance. Observation variance is
  included, with a variance floor of 1e-12. Between-draw variance uses the
  unbiased sample denominator, unlike `baseline_moments_from_samples/3`, which
  retains terminal covariance and reports observation noise separately.
  """
  @spec structured_moments_from_samples(
          [sample()],
          map(),
          [Nx.t()] | Nx.t() | ObservationSchedule.t()
        ) ::
          {[float()], [float()]}
  def structured_moments_from_samples(_samples, _spec, []), do: {[], []}

  def structured_moments_from_samples(samples, spec, h_steps) do
    h_tensor = h_steps_tensor(h_steps)

    if samples == [] or Nx.axis_size(h_tensor, 0) == 0 do
      {[], []}
    else
      {means, within, between} =
        mixture_state_moments(samples, spec, h_tensor,
          between_divisor: max(length(samples) - 1, 1),
          covariance_fun: fn _sample -> nil end,
          type: {:f, 64}
        )

      obs_variance =
        mean(Enum.map(samples, &clamped_variance_number(Map.fetch!(&1, :obs_var))))

      sds =
        Enum.zip_with(within, between, &:math.sqrt(max(&1 + obs_variance, 1.0e-12) + &2))

      {means, sds}
    end
  end

  @doc """
  Projects retained samples into baseline means and state variances.

  Future observation rows are explicit: a row represents one future step.
  Unlike predictive moments, each draw starts from its retained terminal
  `state_covs` entry (or zero when absent/empty), propagation runs in the
  terminal state dtype, and the average projected state variance is clamped at
  zero. Between-draw variance uses the population denominator. Observation
  variance is averaged and returned separately, without being added to state
  variance.

  Empty future rows return an empty baseline. Nonempty rows require samples.
  """
  @spec baseline_moments_from_samples(
          [sample()],
          map(),
          [Nx.t()] | Nx.t() | ObservationSchedule.t()
        ) :: %{
          mean: [float()],
          variance: [float()],
          obs_variance: float()
        }
  def baseline_moments_from_samples(_samples, _spec, []) do
    %{mean: [], variance: [], obs_variance: 0.0}
  end

  def baseline_moments_from_samples([], _spec, _h_steps) do
    raise ArgumentError, "baseline moments require non-empty samples"
  end

  def baseline_moments_from_samples(samples, spec, h_steps) do
    {means, within, between} =
      mixture_state_moments(samples, spec, h_steps_tensor(h_steps),
        between_divisor: length(samples),
        covariance_fun: &terminal_covariance/1,
        type: samples |> hd() |> Map.fetch!(:states) |> List.last() |> Nx.type()
      )

    %{
      mean: means,
      variance: Enum.zip_with(within, between, &(max(&1, 0.0) + &2)),
      obs_variance: mean(Enum.map(samples, &scalar_number(&1.obs_var)))
    }
  end

  defp terminal_covariance(%{state_covs: [_ | _] = covs}), do: List.last(covs)
  defp terminal_covariance(_sample), do: nil

  # Mean and variance of the projected state `h x_t`, pooled over draws.
  #
  # Draws share F and H, and a covariance step `P -> F P F' + Q` is linear in
  # `(P, Q)`, so the average within-draw variance follows from one recursion
  # over the average P and Q. State means stay separate, as rows of one matrix:
  # folding their spread into P would lose the within-draw variance to
  # cancellation when large states offset each other in `h x`.
  defp mixture_state_moments(samples, spec, h_tensor, opts) do
    covariance_fun = Keyword.fetch!(opts, :covariance_fun)
    n = length(samples)

    states =
      samples
      |> Enum.map(&(&1.states |> List.last() |> Nx.flatten() |> Nx.as_type(opts[:type])))
      |> Nx.stack()

    state_dim = Nx.axis_size(states, 1)

    covariance =
      case samples |> Enum.map(covariance_fun) |> Enum.reject(&is_nil/1) do
        [] -> Nx.broadcast(Nx.tensor(0.0, type: {:f, 64}), {state_dim, state_dim})
        covs -> covs |> sum_f64() |> Nx.divide(n)
      end

    q = samples |> Enum.map(&Map.fetch!(&1, :q_matrix)) |> sum_f64() |> Nx.divide(n)

    {means, within, between} = state_moments_defn(states, covariance, spec.f, h_tensor, q)

    between = Nx.divide(between, opts[:between_divisor])
    {Nx.to_flat_list(means), Nx.to_flat_list(within), Nx.to_flat_list(between)}
  end

  defp sum_f64(tensors) do
    tensors |> Enum.map(&Nx.as_type(&1, {:f, 64})) |> Enum.reduce(&Nx.add/2)
  end

  defp mean(values), do: Enum.sum(values) / length(values)

  @doc """
  Projects fixed-variance state moments over a post-period.

  Returns `{means, variances, cumulative_variance}` as tensors. The cumulative
  variance includes cross-step covariance between projected baseline steps.
  """
  defn forecast_moments_defn(x0, p0, f, q, h_post, gap_count) do
    {means, variances, cumulative} =
      forecast_moment_paths_defn(x0, p0, f, q, h_post, gap_count)

    {means, variances, cumulative[-1]}
  end

  # As above, but the third element holds the variance of the running sum after
  # every step, not only the last.
  defn forecast_moment_paths_defn(x0, p0, f, q, h_post, gap_count) do
    x0_t = x0 |> Nx.flatten() |> Nx.as_type({:f, 64})
    p0_t = Nx.as_type(p0, {:f, 64})
    f_t = Nx.as_type(f, {:f, 64})
    q_t = Nx.as_type(q, {:f, 64})
    h_t = Nx.as_type(h_post, {:f, 64})
    gap_limit = Nx.as_type(gap_count, {:s, 64})
    post_count = Nx.axis_size(h_t, 0)
    state_dim = Nx.axis_size(x0_t, 0)

    zero = Nx.tensor(0.0, type: {:f, 64})
    means = Nx.broadcast(zero, {post_count})
    variances = Nx.broadcast(zero, {post_count})
    cumulative_variances = Nx.broadcast(zero, {post_count})

    {_, x_after_gap, p_after_gap, _, _, _} =
      while {i = Nx.tensor(0, type: {:s, 64}), x = x0_t, p = p0_t, f_in = f_t, q_in = q_t,
             gap = gap_limit},
            i < gap do
        x_pred = Nx.dot(f_in, x)
        p_pred = Nx.add(Nx.dot(Nx.dot(f_in, p), Nx.transpose(f_in)), q_in)
        {i + 1, x_pred, p_pred, f_in, q_in, gap}
      end

    state_sum_cov0 = Nx.broadcast(zero, {state_dim})
    cumulative_variance0 = zero

    {_, means_out, variances_out, cumulative_out, _, _, _, _, _, _, _, _} =
      while {i = Nx.tensor(0, type: {:s, 64}), means_acc = means, vars_acc = variances,
             cumulative_acc = cumulative_variances, x = x_after_gap, p = p_after_gap,
             cumulative_var = cumulative_variance0, state_sum_cov = state_sum_cov0, f_in = f_t,
             q_in = q_t, h_in = h_t, zero_in = zero},
            i < post_count do
        x_pred = Nx.dot(f_in, x)
        p_pred = Nx.add(Nx.dot(Nx.dot(f_in, p), Nx.transpose(f_in)), q_in)
        state_sum_cov_pred = Nx.dot(f_in, state_sum_cov)
        h_i = Nx.take(h_in, Nx.reshape(i, {1}), axis: 0) |> Nx.reshape({state_dim})
        mean = Nx.dot(h_i, x_pred)
        ph = Nx.dot(p_pred, h_i)
        raw_variance = Nx.dot(h_i, ph)
        variance = Nx.select(Nx.less(raw_variance, zero_in), zero_in, raw_variance)
        cross_with_previous_sum = Nx.dot(h_i, state_sum_cov_pred)

        cumulative_variance_new =
          cumulative_var
          |> Nx.add(variance)
          |> Nx.add(Nx.multiply(2.0, cross_with_previous_sum))
          |> Nx.max(zero_in)

        state_sum_cov_new = Nx.add(state_sum_cov_pred, ph)

        means_new = Nx.put_slice(means_acc, [i], Nx.reshape(mean, {1}))
        vars_new = Nx.put_slice(vars_acc, [i], Nx.reshape(variance, {1}))

        cumulative_new =
          Nx.put_slice(cumulative_acc, [i], Nx.reshape(cumulative_variance_new, {1}))

        {i + 1, means_new, vars_new, cumulative_new, x_pred, p_pred, cumulative_variance_new,
         state_sum_cov_new, f_in, q_in, h_in, zero_in}
      end

    {means_out, variances_out, cumulative_out}
  end

  defn scalar_trajectories_defn(initial_states, process_vars, obs_vars, keys, opts \\ []) do
    opts = keyword!(opts, [:gap_steps, :steps])
    gap_steps = opts[:gap_steps]
    steps = opts[:steps]
    total_steps = gap_steps + steps
    n = Nx.axis_size(initial_states, 0)
    zero = Nx.tensor(0.0, type: {:f, 64})
    out = Nx.broadcast(zero, {n, steps})

    {_, out, _, _, _, _} =
      while {i = Nx.tensor(0, type: {:s, 64}), out, initial_states, process_vars, obs_vars, keys},
            i < n do
        key = take_time_slice_defn(keys, i)
        sub = Nx.Random.split(key, parts: 2)
        key_process = take_time_slice_defn(sub, 0)
        key_obs = take_time_slice_defn(sub, 1)

        {z_process, _} = Nx.Random.normal(key_process, 0.0, 1.0, shape: {total_steps})
        {z_obs, _} = Nx.Random.normal(key_obs, 0.0, 1.0, shape: {steps})

        sd_process = Nx.sqrt(Nx.max(take_time_slice_defn(process_vars, i), zero))
        sd_obs = Nx.sqrt(Nx.max(take_time_slice_defn(obs_vars, i), zero))

        process_noise = z_process |> Nx.as_type({:f, 64}) |> Nx.multiply(sd_process)
        states = take_time_slice_defn(initial_states, i) + Nx.cumulative_sum(process_noise)
        post_states = Nx.slice_along_axis(states, gap_steps, steps, axis: 0)
        obs_noise = z_obs |> Nx.as_type({:f, 64}) |> Nx.multiply(sd_obs)
        row = Nx.add(post_states, obs_noise)

        out = Nx.put_slice(out, [i, 0], Nx.reshape(row, {1, steps}))
        {i + 1, out, initial_states, process_vars, obs_vars, keys}
      end

    out
  end

  defn structured_trajectories_defn(
         final_states,
         f_mat,
         h_tensor,
         q_matrices,
         obs_vars,
         keys,
         opts \\ []
       ) do
    opts = keyword!(opts, [:gap_steps])
    gap_steps = opts[:gap_steps]
    {n, state_dim} = Nx.shape(final_states)
    {n_steps, _} = Nx.shape(h_tensor)
    total_steps = gap_steps + n_steps
    gap = Nx.as_type(gap_steps, {:s, 64})
    out = Nx.broadcast(Nx.tensor(0.0, type: {:f, 64}), {n, n_steps})

    {_, out, _, _, _, _, _, _} =
      while {i = Nx.tensor(0, type: {:s, 64}), out, final_states, q_matrices, obs_vars, keys,
             f_mat, h_tensor},
            i < n do
        key = take_time_slice_defn(keys, i)
        sub = Nx.Random.split(key, parts: 2)
        key_state = take_time_slice_defn(sub, 0)
        key_obs = take_time_slice_defn(sub, 1)

        {z_state, _} = Nx.Random.normal(key_state, 0.0, 1.0, shape: {total_steps, state_dim})
        {z_obs, _} = Nx.Random.normal(key_obs, 0.0, 1.0, shape: {n_steps})

        row =
          structured_trajectory_defn(
            take_time_slice_defn(final_states, i),
            f_mat,
            h_tensor,
            take_time_slice_defn(q_matrices, i),
            take_time_slice_defn(obs_vars, i),
            Nx.as_type(z_state, {:f, 64}),
            Nx.as_type(z_obs, {:f, 64}),
            gap
          )

        out = Nx.put_slice(out, [i, 0], Nx.reshape(row, {1, n_steps}))
        {i + 1, out, final_states, q_matrices, obs_vars, keys, f_mat, h_tensor}
      end

    out
  end

  defnp structured_trajectory_defn(
          final_state,
          f_mat,
          h_tensor,
          q_matrix,
          obs_var,
          z_state_raw,
          z_obs_raw,
          gap_steps
        ) do
    type = Nx.type(final_state)
    f_t = Nx.as_type(f_mat, type)
    h_t = Nx.as_type(h_tensor, type)
    q_t = Nx.as_type(q_matrix, type)
    obs_var_t = Nx.as_type(obs_var, type)
    {n_steps, _} = Nx.shape(h_t)
    z_state = Nx.as_type(z_state_raw, type)
    z_obs = Nx.as_type(z_obs_raw, type)

    q_diag = Nx.take_diagonal(q_t)
    q_sds = Nx.sqrt(Nx.max(q_diag, Nx.tensor(0.0, type: type)))
    obs_sd = Nx.sqrt(Nx.max(obs_var_t, Nx.tensor(0.0, type: type)))

    {_, gap_state, _, _, _, _} =
      while {i = Nx.tensor(0, type: {:s, 64}), prev_state = final_state, z_s = z_state, f = f_t,
             q_s = q_sds, gap = gap_steps},
            i < gap do
        z_s_i = take_time_slice_defn(z_s, i)
        process_noise = Nx.multiply(z_s_i, q_s)
        next_state = Nx.add(Nx.dot(f, prev_state), process_noise)
        {i + 1, next_state, z_s, f, q_s, gap}
      end

    observations = Nx.broadcast(Nx.tensor(0.0, type: type), {n_steps})

    {_, _, observations_out, _, _, _, _, _, _, _} =
      while {i = Nx.tensor(0, type: {:s, 64}), prev_state = gap_state, obs_acc = observations,
             z_s = z_state, z_o = z_obs, h_in = h_t, f = f_t, q_s = q_sds, obs_s = obs_sd,
             gap = gap_steps},
            i < n_steps do
        z_s_i = take_time_slice_defn(z_s, i + gap)
        process_noise = Nx.multiply(z_s_i, q_s)
        next_state = Nx.add(Nx.dot(f, prev_state), process_noise)
        h_row = take_time_slice_defn(h_in, i)
        predicted_y = Nx.dot(h_row, next_state)
        z_o_i = take_time_slice_defn(z_o, i)
        observed_y = Nx.add(predicted_y, Nx.multiply(z_o_i, obs_s))
        obs_new = Nx.put_slice(obs_acc, [i], Nx.reshape(observed_y, {1}))

        {i + 1, next_state, obs_new, z_s, z_o, h_in, f, q_s, obs_s, gap}
      end

    observations_out
  end

  defnp take_time_slice_defn(tensor, idx) do
    Nx.slice_along_axis(tensor, idx, 1, axis: 0) |> Nx.squeeze(axes: [0])
  end

  # `states` holds one draw per row. Returns, per step, the mean projection, the
  # projected covariance, and the sum of squared deviations between draws.
  defnp state_moments_defn(states, cov, f, h_steps, q_matrix) do
    type = Nx.type(states)
    p0 = Nx.as_type(cov, type)
    f_t = Nx.as_type(f, type)
    f_t_t = Nx.transpose(f_t)
    q_t = Nx.as_type(q_matrix, type)
    h_t = Nx.as_type(h_steps, type)
    horizon = Nx.axis_size(h_t, 0)
    state_dim = Nx.axis_size(h_t, 1)
    zeros = Nx.broadcast(Nx.tensor(0.0, type: {:f, 64}), {horizon})

    {_, means_out, within_out, between_out, _, _, _, _, _, _} =
      while {i = Nx.tensor(0, type: {:s, 64}), means_acc = zeros, within_acc = zeros,
             between_acc = zeros, x = states, p = p0, f_in = f_t, f_trans = f_t_t, q_in = q_t,
             h_in = h_t},
            i < horizon do
        x_pred = Nx.dot(x, f_trans)
        p_pred = Nx.add(Nx.dot(Nx.dot(f_in, p), f_trans), q_in)
        h_i = Nx.take(h_in, Nx.reshape(i, {1}), axis: 0) |> Nx.reshape({state_dim})
        projected = x_pred |> Nx.dot(h_i) |> Nx.as_type({:f, 64})
        mean = Nx.mean(projected)
        deviations = projected - mean
        within = Nx.dot(h_i, Nx.dot(p_pred, h_i)) |> Nx.as_type({:f, 64})
        between = Nx.dot(deviations, deviations)

        {i + 1, Nx.put_slice(means_acc, [i], Nx.reshape(mean, {1})),
         Nx.put_slice(within_acc, [i], Nx.reshape(within, {1})),
         Nx.put_slice(between_acc, [i], Nx.reshape(between, {1})), x_pred, p_pred, f_in, f_trans,
         q_in, h_in}
      end

    {means_out, within_out, between_out}
  end

  defp h_steps_tensor([]), do: Nx.tensor([], type: {:f, 64}) |> Nx.reshape({0, 0})

  defp h_steps_tensor(h_steps) do
    schedule = ObservationSchedule.from_forward(h_steps)
    n_steps = ObservationSchedule.steps(schedule)

    schedule
    |> ObservationSchedule.tensor(n_steps)
    |> Nx.squeeze(axes: [1])
    |> Nx.as_type({:f, 64})
  end

  defp aggregate_prediction_moments([]), do: {[], []}

  defp aggregate_prediction_moments(per_sample) do
    n_samples = length(per_sample)

    mean_columns =
      per_sample
      |> Enum.map(& &1.means)
      |> Utils.transpose_rows()

    var_columns =
      per_sample
      |> Enum.map(& &1.vars)
      |> Utils.transpose_rows()

    means = Enum.map(mean_columns, &(Enum.sum(&1) / n_samples))

    sds =
      mean_columns
      |> Enum.zip(var_columns)
      |> Enum.map(fn {step_means, step_noise_vars} ->
        between = sample_variance(step_means)
        avg_noise = Enum.sum(step_noise_vars) / n_samples
        :math.sqrt(max(between + avg_noise, 1.0e-12))
      end)

    {means, sds}
  end

  defp sample_variance(values) do
    n = length(values)

    if n < 2 do
      0.0
    else
      mean = Enum.sum(values) / n
      Enum.reduce(values, 0.0, fn x, acc -> acc + :math.pow(x - mean, 2) end) / (n - 1)
    end
  end

  # Raises on a non-finite variance, for scalar and structured draws alike. The gamma
  # sampler returns NaN when it exhausts its proposals, and the batched kernel
  # would otherwise carry that silently into the forecast.
  defp stack_scalars(samples, field) do
    samples
    |> Enum.map(fn sample ->
      value = scalar_number(Map.fetch!(sample, field))

      if not is_float(value) do
        raise ArgumentError, "posterior #{field} must be finite, got: #{inspect(value)}"
      end

      value
    end)
    |> Nx.tensor(type: {:f, 64})
  end

  # Applies `fun` to matching slices of `tensors` along the sample axis and
  # returns the resulting rows.
  #
  # A compiler gets every sample at once, for one dispatch and one compiled
  # shape. The evaluator copies the whole output buffer for each sample written
  # to it, so there small batches keep that cost linear in the sample count.
  @evaluator_batch_size 16
  defp in_batches(tensors, fun) do
    n = Nx.axis_size(hd(tensors), 0)
    compiler = Keyword.get(Nx.Defn.default_options(), :compiler, Nx.Defn.Evaluator)
    size = if compiler == Nx.Defn.Evaluator, do: @evaluator_batch_size, else: n

    Enum.flat_map(0..(n - 1)//size, fn start ->
      tensors
      |> Enum.map(&Nx.slice_along_axis(&1, start, min(size, n - start), axis: 0))
      |> fun.()
      |> Nx.to_list()
    end)
  end

  defp scalar_tensor(%Nx.Tensor{} = tensor), do: tensor |> Nx.reshape({}) |> Nx.as_type({:f, 64})
  defp scalar_tensor(number) when is_number(number), do: Nx.tensor(number, type: {:f, 64})

  defp scalar_number(%Nx.Tensor{} = tensor),
    do: tensor |> Nx.reshape({}) |> Nx.as_type({:f, 64}) |> Nx.to_number()

  defp scalar_number(number) when is_number(number), do: number * 1.0

  defp clamped_variance_number(value), do: max(scalar_number(value), 0.0)

  defp non_negative_integer!(value, _name) when is_integer(value) and value >= 0, do: value

  defp non_negative_integer!(value, name) do
    raise ArgumentError, "#{name} must be a non-negative integer, got: #{inspect(value)}"
  end
end
