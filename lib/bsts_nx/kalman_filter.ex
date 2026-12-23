defmodule BstsNx.KalmanFilter do
  @moduledoc """
  Implementation of a linear Kalman filter using the Nx numerical
  computing library.  The Kalman filter is a recursive estimator
  for linear Gaussian state-space models of the form:

      xₖ   = F xₖ₋₁ + wₖ,
      zₖ   = H xₖ   + vₖ,

  where *wₖ* ~ 𝒩(0, Q) is the process noise and *vₖ* ~ 𝒩(0, R)
  is the observation noise.  Here xₖ ∈ ℝⁿ is the hidden state and
  zₖ ∈ ℝᵐ is the observation.  Given a sequence of observations
  {z₁, …, z_T} the filter yields posterior state estimates and
  covariances {x̂₁, …, x̂_T}.

  The functions in this module accept scalars, lists or Nx tensors for the
  transition matrix `F`, process covariance `Q`, and observation covariance
  `R`. The observation mapping `H` additionally accepts an explicit
  `BstsNx.ObservationSchedule`. Internally everything is converted to Nx
  tensors for computation. See `filter/7` for the public API.
  """

  import Nx, only: [dot: 2, transpose: 1, add: 2, subtract: 2]
  import BstsNx.Utils, only: [to_tensor: 1, safe_solve: 2, missing_observation?: 1]
  alias BstsNx.{HostKernels, ObservationSchedule}
  # Require Nx.Defn for compiled implementations
  require Nx.Defn

  @doc """
  Runs a Kalman filter over a sequence of observations.

  * `observations` – list of observations `zₖ`.  Each element can be
    a number, list or tensor.
  * `f` – state transition matrix `F`.
  * `h` – observation matrix `H`.
  * `q` – process noise covariance `Q`.
  * `r` – observation noise covariance `R`.
  * `initial_state` – prior state mean `x₀`.
  * `initial_cov` – prior state covariance `P₀`.

  Returns a list of `{state_estimate, covariance}` pairs for each
  observation in the same order.  Both the state estimates and
  covariances are Nx tensors.  For one-dimensional systems these
  will be scalar tensors.

  ## Examples

      iex> obs = [1.0, 2.0, 3.0]
      iex> f = 1.0
      iex> h = 1.0
      iex> q = 1.0
      iex> r = 1.0
      iex> {x0, p0} = {0.0, 1.0}
      iex> estimates = BstsNx.KalmanFilter.filter(obs, f, h, q, r, x0, p0)
      iex> Enum.map(estimates, fn {x, p} ->
      ...>   {Float.round(Nx.to_number(x), 6), Float.round(Nx.to_number(p), 6)}
      ...> end)
      [{0.666667, 0.666667}, {1.5, 0.625}, {2.428571, 0.619048}]
  """
  @spec filter(
          [number | list | Nx.t()],
          number | list | Nx.t(),
          number | list | Nx.t() | ObservationSchedule.t(),
          number | list | Nx.t(),
          number | list | Nx.t(),
          number | list | Nx.t(),
          number | list | Nx.t()
        ) ::
          [{Nx.t(), Nx.t()}]
  def filter(observations, f, h, q, r, initial_state, initial_cov) do
    # Reuse the forward filter that also records predictions, but only
    # return the filtered estimates to keep backward compatibility.
    {filtered, _predicted} =
      filter_with_pred(observations, f, h, q, r, initial_state, initial_cov)

    filtered
  end

  @doc """
  Forward pass of the Kalman filter that returns both the filtered
  estimates and the one-step-ahead predictions.  This function
  performs the same computation as `filter/7` but also records
  the predicted state and covariance before incorporating each new
  observation.  The returned tuple is `{filtered, predicted}` where
  each element is a list of `{state, covariance}` pairs.

  The `filtered` list contains posterior estimates after each
  observation.  The `predicted` list contains the prior estimates
  immediately before each observation is processed.  Both lists
  are ordered in the same temporal order as the observations.
  """
  @spec filter_with_pred(
          [number | list | Nx.t()],
          number | list | Nx.t(),
          number | list | Nx.t() | ObservationSchedule.t(),
          number | list | Nx.t(),
          number | list | Nx.t(),
          number | list | Nx.t(),
          number | list | Nx.t()
        ) ::
          {[{Nx.t(), Nx.t()}], [{Nx.t(), Nx.t()}]}
  def filter_with_pred(observations, f, h, q, r, initial_state, initial_cov) do
    # Convert static parameters to tensors once.
    # Squeeze trivial {1,1} matrices to scalars so the innovation variance
    # computation stays scalar when H is a squeezed row vector.
    f_t = to_tensor(f)
    q_t = to_tensor(q)
    r_t = to_tensor(r) |> squeeze_1x1()
    obs_list = List.wrap(observations)

    if obs_list == [] do
      {[], []}
    else
      steps = length(obs_list)

      h_series =
        h
        |> ObservationSchedule.kalman_filter_matrices(
          steps,
          observation_dim(obs_list),
          state_dim(initial_state)
        )
        |> Enum.map(&squeeze_scalar_observation_matrix/1)

      # zip observations and h series
      zipped = Enum.zip(obs_list, h_series)

      {{_, _}, filtered, predicted} =
        Enum.reduce(zipped, {{to_tensor(initial_state), to_tensor(initial_cov)}, [], []}, fn {z,
                                                                                              h_i},
                                                                                             {{x_prev,
                                                                                               p_prev},
                                                                                              filt_acc,
                                                                                              pred_acc} ->
          # one-step ahead prediction
          x_pred = mul_or_dot(f_t, x_prev)
          p_pred = add(mul_or_dot(mul_or_dot(f_t, p_prev), transpose(f_t)), q_t)
          # record prediction
          pred_acc2 = [{x_pred, p_pred} | pred_acc]
          # update with observation; handle missing observations (nil)
          if missing_observation?(z) do
            # No observation (nil or NaN): skip update
            x_new = x_pred
            p_new = p_pred
            filt_acc2 = [{x_new, p_new} | filt_acc]
            {{x_new, p_new}, filt_acc2, pred_acc2}
          else
            # update with actual observation
            z_t = to_tensor(z)
            y = subtract(z_t, mul_or_dot(h_i, x_pred))
            s = add(mul_or_dot(mul_or_dot(h_i, p_pred), transpose(h_i)), r_t)
            # Compute Kalman gain K = P * H^T * S^{-1}.
            # For scalar S use dot+division; otherwise use solve for stability.
            # dot(p_pred, h_i) correctly handles both scalar (multiply) and
            # multi-dim state (matrix-vector product giving K as a vector).
            k =
              if Nx.rank(s) == 0 do
                near_zero_s = Nx.less(Nx.abs(s), 1.0e-15)
                safe_s = Nx.select(near_zero_s, Nx.tensor(1.0), s)
                k_raw = mul_or_dot(p_pred, h_i) |> Nx.divide(safe_s)
                Nx.select(near_zero_s, Nx.broadcast(0.0, Nx.shape(x_pred)), k_raw)
              else
                # Solve S * X = H * P_pred for X; the result has shape (m x n)'
                rhs =
                  if Nx.rank(p_pred) == 0 do
                    Nx.multiply(h_i, p_pred)
                  else
                    mul_or_dot(h_i, p_pred)
                  end

                k_t = safe_solve(s, rhs)
                transpose(k_t)
              end

            # State update: use dot for matrix K (multi-dim obs), multiply for vector/scalar K
            k_times_y = if Nx.rank(k) >= 2, do: mul_or_dot(k, y), else: Nx.multiply(k, y)
            x_new = add(x_pred, k_times_y)
            # Joseph form covariance update: (I - K H) P (I - K H)' + K R K'
            p_new =
              if Nx.rank(p_pred) == 0 do
                i_kh = Nx.subtract(1.0, Nx.multiply(k, h_i))
                i_term = Nx.multiply(Nx.multiply(i_kh, p_pred), i_kh)
                k_term = k |> Nx.multiply(r_t) |> Nx.multiply(k)
                Nx.add(i_term, k_term)
              else
                n = Nx.axis_size(p_pred, 0)
                identity = Nx.eye(n)
                # When K is a vector (multi-dim state, scalar obs), K*H is an
                # outer product; when K is a matrix, use standard dot.
                kh =
                  if Nx.rank(k) < 2 do
                    Nx.outer(Nx.flatten(k), Nx.flatten(h_i))
                  else
                    mul_or_dot(k, h_i)
                  end

                i_kh = subtract(identity, kh)

                kr_kt =
                  if Nx.rank(k) < 2 do
                    Nx.outer(Nx.flatten(k), Nx.flatten(k)) |> Nx.multiply(r_t)
                  else
                    mul_or_dot(mul_or_dot(k, r_t), transpose(k))
                  end

                add(mul_or_dot(mul_or_dot(i_kh, p_pred), transpose(i_kh)), kr_kt)
              end

            # accumulate filtered estimates
            filt_acc2 = [{x_new, p_new} | filt_acc]
            {{x_new, p_new}, filt_acc2, pred_acc2}
          end
        end)

      {Enum.reverse(filtered), Enum.reverse(predicted)}
    end
  end

  @doc """
  Compiled Kalman filter implementation for one‑dimensional systems.

  This function uses `Nx.Defn` to JIT compile the Kalman filter for
  improved performance.  It supports both constant and time‑varying
  observation matrices in the scalar case, as well as missing data.

  * `observations` – an `Nx` tensor of shape `{t}` containing the
    observations.  Missing observations should be encoded as
    `Nx.Constants.nan/0` in the tensor.  When an observation is
    `NaN` the filter performs only the prediction step and skips the
    update.
  * `f` – the scalar state transition parameter.  If an `Nx` tensor is
    supplied, it must be 0‑dimensional.
  * `h` – the observation parameter, either a scalar or a length‑`t`
    vector tensor.  When a vector is provided, its `i`‑th element is
    used as the observation matrix at time step `i` (time‑varying
    regressor).  For a scalar, it is broadcast to all time steps.
  * `q` – process noise variance (scalar).
  * `r` – observation noise variance (scalar).
  * `x0` – initial state mean.
  * `p0` – initial state variance.

  Returns a tuple `{states, variances}` where both elements are
  tensors of shape `{t}` containing the posterior state means and
  variances, respectively.

  Example:

  ```elixir
  nan = Nx.Constants.nan()
  obs = Nx.concatenate([Nx.tensor([1.0]), Nx.broadcast(nan, {1}), Nx.tensor([3.0])])
  h_vec = Nx.tensor([1.0, 2.0, 1.0])
  {xs, _ps} = BstsNx.KalmanFilter.filter_defn(obs, 1.0, h_vec, 0.1, 0.5, 0.0, 1.0)
  # The second observation is missing (NaN); state prediction is used without update.
  Nx.shape(xs)
  #=> {3}
  ```
  """
  @spec filter_defn(
          Nx.t(),
          number | Nx.t(),
          number | Nx.t() | ObservationSchedule.t(),
          number | Nx.t(),
          number | Nx.t(),
          number,
          number
        ) :: {Nx.t(), Nx.t()}
  def filter_defn(observations, f, h, q, r, x0, p0) do
    type = {:f, 64}
    obs_t = Nx.as_type(observations, type)

    t = Nx.axis_size(obs_t, 0)
    f_t = to_tensor(f) |> Nx.as_type(type)

    h_vec =
      h
      |> ObservationSchedule.from_filter_defn(t)
      |> ObservationSchedule.tensor(t)
      |> Nx.squeeze(axes: [1, 2])
      |> Nx.as_type(type)

    # convert q, r, x0, p0 to scalar tensors outside defn
    q_t = to_tensor(q) |> Nx.as_type(type)
    r_t = to_tensor(r) |> Nx.as_type(type)
    x0_t = to_tensor(x0) |> Nx.as_type(type)
    p0_t = to_tensor(p0) |> Nx.as_type(type)

    HostKernels.run(
      [obs_t, f_t, h_vec, q_t, r_t, x0_t, p0_t],
      fn -> HostKernels.filter_scalar(obs_t, f_t, h_vec, q_t, r_t, x0_t, p0_t) end,
      fn -> filter_defn_vec(obs_t, f_t, h_vec, q_t, r_t, x0_t, p0_t) end
    )
  end

  @doc """
  Compiled Kalman filter for multi-dimensional state with scalar observations.

  Inputs:
    * `observations` shape `{t}` (missing values encoded as NaN)
    * `f` shape `{n, n}`
    * `h` static row shape `{n}` / `{1, n}` or time-varying shape `{t, n}`
    * `q` shape `{n, n}` (or scalar when `n == 1`)
    * `r` scalar
    * `x0` shape `{n}` (or scalar when `n == 1`)
    * `p0` shape `{n, n}` (or scalar when `n == 1`)

  Returns `{xs, ps}` with shapes `{t, n}` and `{t, n, n}`.
  """
  @spec filter_defn_multi(
          Nx.t(),
          number | Nx.t(),
          number | Nx.t() | ObservationSchedule.t(),
          number | Nx.t(),
          number | Nx.t(),
          number | Nx.t(),
          number | Nx.t()
        ) :: {Nx.t(), Nx.t()}
  def filter_defn_multi(observations, f, h, q, r, x0, p0) do
    type = {:f, 64}
    obs_t = Nx.as_type(observations, type)
    t = Nx.axis_size(obs_t, 0)
    f_t = to_tensor(f) |> Nx.as_type(type)
    x0_t = to_tensor(x0) |> Nx.flatten() |> Nx.as_type(type)
    n = Nx.axis_size(x0_t, 0)

    h_t =
      h
      |> ObservationSchedule.from_filter_defn_multi(t, n)
      |> ObservationSchedule.tensor(t)
      |> Nx.squeeze(axes: [1])
      |> Nx.as_type(type)

    q_t = q |> to_tensor() |> ensure_square_matrix_for_multi(n, "q") |> Nx.as_type(type)
    p0_t = p0 |> to_tensor() |> ensure_square_matrix_for_multi(n, "p0") |> Nx.as_type(type)
    r_t = to_tensor(r) |> squeeze_1x1() |> Nx.as_type(type)

    HostKernels.run(
      [obs_t, f_t, h_t, q_t, r_t, x0_t, p0_t],
      fn -> HostKernels.filter_matrix(obs_t, f_t, h_t, q_t, r_t, x0_t, p0_t) end,
      fn -> filter_defn_multi_impl(obs_t, f_t, h_t, q_t, r_t, x0_t, p0_t) end
    )
  end

  # compiled defn that accepts vector h for each time step and supports missing data via NaN sentinel.
  Nx.Defn.defn filter_defn_vec(observations, f_t, h_vec, q_t, r_t, x0, p0) do
    t = Nx.axis_size(observations, 0)
    zero_x = Nx.tensor(0.0, type: Nx.type(x0))
    zero_p = Nx.tensor(0.0, type: Nx.type(p0))
    # initialise accumulators
    xs = Nx.broadcast(zero_x, {t})
    ps = Nx.broadcast(zero_p, {t})
    # loop over observations
    #
    # Note: in newer Nx versions, values referenced inside `while` must be part
    # of the while state to avoid defn context mismatches.
    {_, _, _, xs_out, ps_out, _, _, _, _, _} =
      while {i = 0, x = x0, p = p0, xs_acc = xs, ps_acc = ps, obs = observations, h = h_vec,
             f = f_t, q = q_t, r = r_t},
            i < t do
        # get current observation and regressor at time i
        z = Nx.squeeze(Nx.slice(obs, [i], [1]))
        h_i = Nx.squeeze(Nx.slice(h, [i], [1]))
        # prediction step
        x_pred = f * x
        p_pred = f * p * f + q
        # compute update quantities
        y = z - h_i * x_pred
        s = h_i * p_pred * h_i + r
        # Guard against s==0 (zero innovation variance) to prevent division by zero
        near_zero_s = Nx.abs(s) < 1.0e-15
        safe_s = Nx.select(near_zero_s, 1.0, s)
        k = Nx.select(near_zero_s, 0.0, p_pred * h_i / safe_s)
        x_updated = x_pred + k * y
        # Joseph form covariance update
        i_kh = 1.0 - k * h_i
        p_updated = i_kh * p_pred * i_kh + k * r * k
        # detect missing observation: z is NaN => missing
        update_flag = Nx.equal(z, z)
        # choose between prediction and update based on presence of observation
        x_new = Nx.select(update_flag, x_updated, x_pred)
        p_new = Nx.select(update_flag, p_updated, p_pred)
        # store results
        xs_updated = Nx.put_slice(xs_acc, [i], Nx.reshape(x_new, {1}))
        ps_updated = Nx.put_slice(ps_acc, [i], Nx.reshape(p_new, {1}))
        {i + 1, x_new, p_new, xs_updated, ps_updated, obs, h, f, q, r}
      end

    {xs_out, ps_out}
  end

  Nx.Defn.defn filter_defn_multi_impl(observations, f_t, h_t, q_t, r_t, x0, p0) do
    t = Nx.axis_size(observations, 0)
    n = Nx.axis_size(x0, 0)
    zero_x = Nx.tensor(0.0, type: Nx.type(x0))
    zero_p = Nx.tensor(0.0, type: Nx.type(p0))
    xs = Nx.broadcast(zero_x, {t, n})
    ps = Nx.broadcast(zero_p, {t, n, n})
    i_n = Nx.eye(n, type: Nx.type(p0))

    {_, _, _, xs_out, ps_out, _, _, _, _, _, _} =
      while {i = 0, x = x0, p = p0, xs_acc = xs, ps_acc = ps, obs = observations, h = h_t,
             f = f_t, q = q_t, r = r_t, i_eye = i_n},
            i < t do
        z = Nx.squeeze(Nx.slice(obs, [i], [1]))
        h_i = Nx.take(h, Nx.reshape(i, {1}), axis: 0) |> Nx.squeeze(axes: [0])

        x_pred = Nx.dot(f, x)
        p_pred = Nx.add(Nx.dot(Nx.dot(f, p), Nx.transpose(f)), q)

        h_row = Nx.new_axis(h_i, 0)
        y = Nx.subtract(z, Nx.dot(h_i, x_pred))

        s =
          h_row
          |> Nx.dot(p_pred)
          |> Nx.dot(Nx.transpose(h_row))
          |> Nx.squeeze()
          |> Nx.add(r)

        near_zero_s = Nx.less(Nx.abs(s), 1.0e-15)
        safe_s = Nx.select(near_zero_s, Nx.tensor(1.0), s)
        k_raw = p_pred |> Nx.dot(h_i) |> Nx.divide(safe_s)
        zero_k = Nx.multiply(Nx.sum(p_pred, axes: [1]), 0.0)
        k = Nx.select(near_zero_s, zero_k, k_raw)

        x_updated = Nx.add(x_pred, Nx.multiply(k, y))

        k_col = Nx.new_axis(k, 1)
        kh = Nx.dot(k_col, h_row)
        i_kh = Nx.subtract(i_eye, kh)
        kr_kt = Nx.outer(k, k) |> Nx.multiply(r)

        p_updated =
          i_kh
          |> Nx.dot(p_pred)
          |> Nx.dot(Nx.transpose(i_kh))
          |> Nx.add(kr_kt)
          |> then(&Nx.multiply(Nx.add(&1, Nx.transpose(&1)), 0.5))

        update_flag = Nx.equal(z, z)
        x_new = Nx.select(update_flag, x_updated, x_pred)
        p_new = Nx.select(update_flag, p_updated, p_pred)

        xs_updated = Nx.put_slice(xs_acc, [i, 0], Nx.new_axis(x_new, 0))
        ps_updated = Nx.put_slice(ps_acc, [i, 0, 0], Nx.new_axis(p_new, 0))

        {i + 1, x_new, p_new, xs_updated, ps_updated, obs, h, f, q, r, i_eye}
      end

    {xs_out, ps_out}
  end

  defp squeeze_scalar_observation_matrix(%Nx.Tensor{} = h) do
    case Nx.shape(h) do
      {1, 1} -> Nx.squeeze(h)
      {1, _state_dim} -> Nx.squeeze(h, axes: [0])
      _shape -> h
    end
  end

  # Squeezes trivial {1,1} matrices or {1} vectors to scalars
  defp squeeze_1x1(%Nx.Tensor{} = t) do
    case Nx.shape(t) do
      {1, 1} -> Nx.squeeze(t)
      {1} -> Nx.squeeze(t)
      _ -> t
    end
  end

  defp squeeze_1x1(t), do: t

  defp ensure_square_matrix_for_multi(%Nx.Tensor{} = t, n, _name) do
    cond do
      Nx.rank(t) == 0 and n == 1 ->
        Nx.reshape(t, {1, 1})

      Nx.rank(t) == 2 and Nx.shape(t) == {n, n} ->
        t

      true ->
        raise ArgumentError,
              "expected square matrix shape {#{n}, #{n}}, got: #{inspect(Nx.shape(t))}"
    end
  end

  # Infers observation dimension from the first non-missing observation.
  # Scalars -> 1, vectors -> length, matrices -> row count.
  defp state_dim(initial_state) do
    state = to_tensor(initial_state)
    if Nx.rank(state) == 0, do: 1, else: Nx.axis_size(state, 0)
  end

  # nil when every observation is missing and the dimension is unknown.
  defp observation_dim(obs_list) do
    obs_list
    |> Enum.find(&(not missing_observation?(&1)))
    |> case do
      nil ->
        nil

      %Nx.Tensor{} = t ->
        case Nx.rank(t) do
          0 -> 1
          1 -> Nx.axis_size(t, 0)
          _ -> Nx.axis_size(t, 0)
        end

      v when is_number(v) ->
        1

      list when is_list(list) ->
        length(list)
    end
  end

  # Nx.dot handles all rank combinations used here; keep scalar/scalar explicit.
  defp mul_or_dot(a, b) do
    case {Nx.rank(a), Nx.rank(b)} do
      {0, 0} ->
        Nx.multiply(a, b)

      _ ->
        dot(a, b)
    end
  end
end
