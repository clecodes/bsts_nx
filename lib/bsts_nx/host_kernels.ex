defmodule BstsNx.HostKernels do
  @moduledoc false
  # Plain-float versions of the Kalman filter, RTS smoother and simulation
  # smoother.
  #
  # Without a defn compiler, `Nx.Defn.Evaluator` interprets the time loop one
  # tensor op at a time. Every step pays Nx dispatch for scalar-sized work, and
  # each `put_slice` copies the whole `{t, n, n}` accumulator, so a pass costs
  # O(t^2 n^4) bytes on top. `Nx.LinAlg.cholesky/1` and `solve/2` are also
  # interpreted element by element on `Nx.BinaryBackend`.
  #
  # These kernels run the same recursions over lists of floats. They evaluate
  # every sum in the order `Nx.BinaryBackend` does, so results are bit-identical
  # to the defn kernels rather than merely close. `test/host_kernels_test.exs`
  # asserts that equality; keep the two in step when editing either.
  #
  # BEAM floats cannot hold NaN or infinity: overflow raises `ArithmeticError`.
  # `run/3` treats that, a non-finite input, or a singular pivot as "not ours"
  # and reruns the defn kernel, which keeps its existing non-finite behaviour.

  @f64 {:f, 64}
  @jitter 1.0e-6
  @min_covariance 1.0e-12

  # Nx evaluates two literals as f32 constants: the comparison threshold in the
  # kernels, and the default `eps: 1.0e-10` of `Nx.LinAlg.cholesky/1`. The
  # rounding can change a result, so it is reproduced.
  <<near_zero::float-32>> = <<1.0e-15::float-32>>
  <<cholesky_eps::float-32>> = <<1.0e-10::float-32>>
  @near_zero near_zero
  @cholesky_eps cholesky_eps

  @doc """
  Runs `host_fun` when `tensors` can be handled on the host, else `defn_fun`.

  Pass the PRNG key of a sampling kernel as `key`: a vectorized one draws a batch
  of trajectories, which only the defn kernels support.
  """
  def run(tensors, key \\ nil, host_fun, defn_fun) do
    if supported?(tensors) and not vectorized?(key) do
      try do
        host_fun.()
      rescue
        ArithmeticError -> defn_fun.()
      catch
        :throw, :host_kernel_unsupported -> defn_fun.()
      end
    else
      defn_fun.()
    end
  end

  defp supported?(tensors) do
    evaluator?() and match?({Nx.BinaryBackend, _}, Nx.default_backend()) and
      Enum.all?(tensors, &host_f64?/1)
  end

  defp evaluator? do
    Keyword.get(Nx.Defn.default_options(), :compiler, Nx.Defn.Evaluator) == Nx.Defn.Evaluator
  end

  # Axis names would be lost on the way through lists.
  defp host_f64?(%Nx.Tensor{type: @f64, vectorized_axes: [], data: %Nx.BinaryBackend{}} = t),
    do: Enum.all?(t.names, &is_nil/1)

  defp host_f64?(_other), do: false

  defp vectorized?(%Nx.Tensor{vectorized_axes: [_ | _]}), do: true
  defp vectorized?(_key), do: false

  # ---------------------------------------------------------------------------
  # Scalar state
  # ---------------------------------------------------------------------------

  def filter_scalar(obs, f, h, q, r, x0, p0) do
    {xs, ps} =
      filter_scalar_loop(
        Nx.to_flat_list(obs),
        finite_list(h),
        finite(f),
        finite(q),
        finite(r),
        finite(x0),
        finite(p0),
        [],
        []
      )

    {vector(Enum.reverse(xs)), vector(Enum.reverse(ps))}
  end

  defp filter_scalar_loop([], [], _f, _q, _r, _x, _p, xs, ps), do: {xs, ps}

  defp filter_scalar_loop([z | obs], [h | hs], f, q, r, x, p, xs, ps) do
    x_pred = f * x
    p_pred = f * p * f + q

    {x_new, p_new} =
      if z == :nan do
        {x_pred, p_pred}
      else
        y = z - h * x_pred
        s = h * p_pred * h + r
        k = if abs(s) < @near_zero, do: 0.0, else: p_pred * h / s
        i_kh = 1.0 - k * h
        {x_pred + k * y, i_kh * p_pred * i_kh + k * r * k}
      end

    filter_scalar_loop(obs, hs, f, q, r, x_new, p_new, [x_new | xs], [p_new | ps])
  end

  def rts_scalar(xs, ps, f, q) do
    f = finite(f)
    q = finite(q)
    [x_last | xs_rev] = xs |> finite_list() |> Enum.reverse()
    [p_last | ps_rev] = ps |> finite_list() |> Enum.reverse()
    {sxs, sps} = rts_scalar_loop(xs_rev, ps_rev, f, q, x_last, p_last, [x_last], [p_last])
    {vector(sxs), vector(sps)}
  end

  defp rts_scalar_loop([], [], _f, _q, _xn, _pn, sxs, sps), do: {sxs, sps}

  defp rts_scalar_loop([x | xs], [p | ps], f, q, x_next, p_next, sxs, sps) do
    p_pred = f * p * f + q
    c = if abs(p_pred) < @near_zero, do: 0.0, else: p * f / p_pred
    x_smooth = x + c * (x_next - f * x)
    p_smooth = p + c * (p_next - p_pred) * c
    rts_scalar_loop(xs, ps, f, q, x_smooth, p_smooth, [x_smooth | sxs], [p_smooth | sps])
  end

  def simulate_scalar(xs, ps, f, q, key) do
    {eps, key_out} = Nx.Random.normal(key, 0.0, 1.0, shape: {Nx.axis_size(xs, 0)})
    f = finite(f)
    q = finite(q)
    [x_last | xs_rev] = xs |> finite_list() |> Enum.reverse()
    [p_last | ps_rev] = ps |> finite_list() |> Enum.reverse()
    [e_last | eps_rev] = eps |> finite_list() |> Enum.reverse()

    state = x_last + :math.sqrt(max(p_last, @min_covariance)) * e_last
    states = simulate_scalar_loop(xs_rev, ps_rev, eps_rev, f, q, state, [state])
    {vector(states), key_out}
  end

  defp simulate_scalar_loop([], [], [], _f, _q, _next, states), do: states

  defp simulate_scalar_loop([x | xs], [p | ps], [e | eps], f, q, next, states) do
    p_pred = f * p * f + q
    j = if abs(p_pred) < @near_zero, do: 0.0, else: p * f / p_pred
    mean = x + j * (next - f * x)
    cov = max(p * (1.0 - j * f), @min_covariance)
    state = mean + :math.sqrt(cov) * e
    simulate_scalar_loop(xs, ps, eps, f, q, state, [state | states])
  end

  # ---------------------------------------------------------------------------
  # Matrix state
  # ---------------------------------------------------------------------------

  def filter_matrix(obs, f, h, q, r, x0, p0) do
    n = Nx.axis_size(x0, 0)
    t = Nx.axis_size(obs, 0)
    f = square_rows(f, n)
    q = square_rows(q, n)
    r = finite(r)

    {_x, _p, xs, ps} =
      obs
      |> Nx.to_flat_list()
      |> Enum.zip(finite_rows(h))
      |> Enum.reduce({finite_list(x0), finite_rows(p0), [], []}, fn {z, h_row}, {x, p, xs, ps} ->
        x_pred = mat_vec(f, x)
        p_pred = f |> mul(p) |> mul_transposed(f) |> add(q)

        {x_new, p_new} =
          if z == :nan do
            {x_pred, p_pred}
          else
            filter_matrix_update(z, h_row, r, x_pred, p_pred)
          end

        {x_new, p_new, [floats(x_new) | xs], [rows_binary(p_new) | ps]}
      end)

    {tensor(Enum.reverse(xs), {t, n}), tensor(Enum.reverse(ps), {t, n, n})}
  end

  defp filter_matrix_update(z, h, r, x_pred, p_pred) do
    y = z - dot(h, x_pred, 0.0)
    s = dot(combine(h, p_pred), h, 0.0) + r

    k =
      if abs(s) < @near_zero do
        Enum.map(h, fn _ -> 0.0 end)
      else
        p_pred |> mat_vec(h) |> Enum.map(&(&1 / s))
      end

    i_kh = identity_minus_outer(k, h)
    joseph = i_kh |> mul(p_pred) |> mul_transposed(i_kh)

    {axpy(y, k, x_pred), joseph |> add_scaled_outer(k, k, r) |> symmetrize()}
  end

  def rts_matrix(xs, ps, f, q) do
    {t, n} = Nx.shape(xs)
    f = square_rows(f, n)
    q = square_rows(q, n)
    [x_last | xs_rev] = xs |> finite_rows() |> Enum.reverse()
    [p_last | ps_rev] = matrices_reversed(ps, n)

    {_x, _p, sxs, sps} =
      xs_rev
      |> Enum.zip(ps_rev)
      |> Enum.reduce(
        {x_last, p_last, [floats(x_last)], [rows_binary(p_last)]},
        fn {x, p}, {x_next, p_next, sxs, sps} ->
          {x_pred, p_pred, gain} = predict_and_gain(x, p, f, q)
          x_smooth = add_vec(x, mat_vec(gain, sub_vec(x_next, x_pred)))

          p_smooth =
            p |> add(gain |> mul(sub(p_next, p_pred)) |> mul_transposed(gain)) |> symmetrize()

          {x_smooth, p_smooth, [floats(x_smooth) | sxs], [rows_binary(p_smooth) | sps]}
        end
      )

    {tensor(sxs, {t, n}), tensor(sps, {t, n, n})}
  end

  def simulate_matrix(xs, ps, f, q, key) do
    {t, n} = Nx.shape(xs)
    {eps, key_out} = Nx.Random.normal(key, 0.0, 1.0, shape: {t, n})
    f = square_rows(f, n)
    q = square_rows(q, n)
    [x_last | xs_rev] = xs |> finite_rows() |> Enum.reverse()
    [p_last | ps_rev] = matrices_reversed(ps, n)
    [e_last | eps_rev] = eps |> finite_rows() |> Enum.reverse()

    state = add_vec(x_last, cholesky_times(symmetrize(p_last), e_last))

    {_state, states} =
      [xs_rev, ps_rev, eps_rev]
      |> Enum.zip_reduce({state, [floats(state)]}, fn [x, p, e], {next, states} ->
        {x_pred, p_pred, gain} = predict_and_gain(x, p, f, q)
        mean = add_vec(x, mat_vec(gain, sub_vec(next, x_pred)))
        cov = p |> sub(gain |> mul(p_pred) |> mul_transposed(gain)) |> symmetrize()
        state = add_vec(mean, cholesky_times(cov, e))
        {state, [floats(state) | states]}
      end)

    {tensor(states, {t, n}), key_out}
  end

  # One-step prediction from the filtered moments, and the smoother gain
  # `P F' (F P F' + Q + jitter I)^-1`.
  defp predict_and_gain(x, p, f, q) do
    fp = mul(f, p)
    p_pred = fp |> mul_transposed(f) |> add(q)
    gain = p_pred |> add_diagonal(@jitter) |> solve(fp) |> transpose()
    {mat_vec(f, x), p_pred, gain}
  end

  # ---------------------------------------------------------------------------
  # Linear algebra on lists of rows
  # ---------------------------------------------------------------------------

  # `a * b`. Rows of `a` select rows of `b`, so zeros in `a` cost nothing: a
  # seasonal transition matrix multiplies in O(n^2), not O(n^3).
  defp mul(a, b), do: Enum.map(a, &combine(&1, b))

  # `a * transpose(b)`, arranged so that `b` is the sparse left factor.
  defp mul_transposed(a, b), do: b |> mul(transpose(a)) |> transpose()

  # Linear combination of rows: `sum_k coefs[k] * rows[k]`, in increasing `k`.
  defp combine(coefs, rows), do: combine(coefs, rows, hd(rows), nil)

  defp combine([c | cs], [_row | rows], template, acc) when c == 0.0,
    do: combine(cs, rows, template, acc)

  defp combine([c | cs], [row | rows], template, nil),
    do: combine(cs, rows, template, scale(c, row))

  defp combine([c | cs], [row | rows], template, acc),
    do: combine(cs, rows, template, axpy(c, row, acc))

  defp combine([], _rows, template, nil), do: zeros(template)
  defp combine([], _rows, _template, acc), do: acc

  defp zeros([_ | rest]), do: [0.0 | zeros(rest)]
  defp zeros([]), do: []

  defp scale(c, [x | xs]), do: [c * x | scale(c, xs)]
  defp scale(_c, []), do: []

  # `c * xs + ys`
  defp axpy(c, [x | xs], [y | ys]), do: [c * x + y | axpy(c, xs, ys)]
  defp axpy(_c, [], []), do: []

  defp dot([x | xs], [y | ys], acc), do: dot(xs, ys, x * y + acc)
  defp dot([], [], acc), do: acc

  defp mat_vec(rows, v), do: Enum.map(rows, &dot(&1, v, 0.0))

  defp add_vec([x | xs], [y | ys]), do: [x + y | add_vec(xs, ys)]
  defp add_vec([], []), do: []

  defp sub_vec([x | xs], [y | ys]), do: [x - y | sub_vec(xs, ys)]
  defp sub_vec([], []), do: []

  defp add([a | as], [b | bs]), do: [add_vec(a, b) | add(as, bs)]
  defp add([], []), do: []

  defp sub([a | as], [b | bs]), do: [sub_vec(a, b) | sub(as, bs)]
  defp sub([], []), do: []

  defp transpose([[] | _]), do: []

  defp transpose(rows) do
    {heads, tails} = split_heads(rows)
    [heads | transpose(tails)]
  end

  defp split_heads([[h | t] | rows]) do
    {heads, tails} = split_heads(rows)
    {[h | heads], [t | tails]}
  end

  defp split_heads([]), do: {[], []}

  defp symmetrize(m), do: average(m, transpose(m))

  defp average([a | as], [b | bs]), do: [average_vec(a, b) | average(as, bs)]
  defp average([], []), do: []

  defp average_vec([x | xs], [y | ys]), do: [(x + y) * 0.5 | average_vec(xs, ys)]
  defp average_vec([], []), do: []

  defp add_diagonal(rows, value), do: add_diagonal(rows, value, 0)
  defp add_diagonal([row | rows], v, i), do: [add_at(row, i, v) | add_diagonal(rows, v, i + 1)]
  defp add_diagonal([], _v, _i), do: []

  defp add_at([x | xs], 0, v), do: [x + v | xs]
  defp add_at([x | xs], i, v), do: [x | add_at(xs, i - 1, v)]

  defp diagonal(rows), do: diagonal(rows, 0)
  defp diagonal([row | rows], i), do: [Enum.at(row, i) | diagonal(rows, i + 1)]
  defp diagonal([], _i), do: []

  # `I - k h'`
  defp identity_minus_outer(k, h) do
    k
    |> Enum.with_index()
    |> Enum.map(fn {ki, i} -> identity_minus_row(h, ki, i) end)
  end

  defp identity_minus_row([h | hs], k, 0), do: [1.0 - k * h | identity_minus_row(hs, k, -1)]
  defp identity_minus_row([h | hs], k, i), do: [0.0 - k * h | identity_minus_row(hs, k, i - 1)]
  defp identity_minus_row([], _k, _i), do: []

  # `m + (u v') * c`
  defp add_scaled_outer([row | rows], [u | us], v, c),
    do: [add_scaled_row(row, u, v, c) | add_scaled_outer(rows, us, v, c)]

  defp add_scaled_outer([], [], _v, _c), do: []

  defp add_scaled_row([x | xs], u, [v | vs], c),
    do: [x + u * v * c | add_scaled_row(xs, u, vs, c)]

  defp add_scaled_row([], _u, [], _c), do: []

  # Solves `a x = b` by LU with partial pivoting. Each working row is
  # `{l, rest, b}`: the multipliers found so far, the unreduced tail, and the
  # matching right-hand-side row.
  defp solve(a, b) do
    {lower, upper} =
      a |> Enum.zip_with(b, fn row, b_row -> {[], row, b_row} end) |> lu_loop([], [])

    lower
    |> forward_substitute([])
    |> back_substitute(upper)
  end

  defp lu_loop([], lower, upper), do: {Enum.reverse(lower), upper}

  defp lu_loop(rows, lower, upper) do
    [{l, [pivot | u_tail], b_row} | rest] = bring_pivot_first(rows)
    if pivot == 0.0, do: throw(:host_kernel_unsupported)

    rest =
      Enum.map(rest, fn {li, [a | tail], bi} ->
        m = a / pivot
        {[m | li], subtract_scaled(tail, m, u_tail), bi}
      end)

    lu_loop(rest, [{Enum.reverse(l), b_row} | lower], [{pivot, Enum.reverse(u_tail)} | upper])
  end

  defp subtract_scaled(xs, m, _us) when m == 0.0, do: xs
  defp subtract_scaled([x | xs], m, [u | us]), do: [x - m * u | subtract_scaled(xs, m, us)]
  defp subtract_scaled([], _m, []), do: []

  # Swaps the first row with the first row of largest leading magnitude.
  defp bring_pivot_first([{_, [first | _], _} = head | rest] = rows) do
    {_, index, _} =
      Enum.reduce(rest, {abs(first), 0, 1}, fn {_, [x | _], _}, {best, best_i, i} ->
        if abs(x) > best, do: {abs(x), i, i + 1}, else: {best, best_i, i + 1}
      end)

    if index == 0 do
      rows
    else
      {before, [pivot_row | later]} = Enum.split(rest, index - 1)
      [pivot_row | before] ++ [head | later]
    end
  end

  defp forward_substitute([], solved), do: solved

  defp forward_substitute([{[], b_row} | rows], []), do: forward_substitute(rows, [b_row])

  defp forward_substitute([{l, b_row} | rows], solved),
    do: forward_substitute(rows, solved ++ [sub_vec(b_row, combine(l, solved))])

  # `upper` and `solved` are both ordered from the last unknown to the first,
  # which is also the order Nx accumulates the sum in.
  defp back_substitute(ys, upper) do
    ys
    |> Enum.reverse()
    |> Enum.zip(upper)
    |> Enum.reduce([], fn
      {y, {pivot, []}}, [] -> [divide(y, pivot)]
      {y, {pivot, u}}, solved -> solved ++ [divide(sub_vec(y, combine(u, solved)), pivot)]
    end)
    |> Enum.reverse()
  end

  defp divide([x | xs], d), do: [x / d | divide(xs, d)]
  defp divide([], _d), do: []

  # `chol(cov) * eps` with the defn kernel's regularisation: lift the diagonal
  # to at least `jitter`, retry once with a larger shift, then fall back to a
  # scaled identity.
  defp cholesky_times(cov, eps) do
    cov = symmetrize(cov)
    shift = max(@jitter - Enum.min(diagonal(cov)), 0.0)
    cov = add_diagonal(cov, @jitter + shift)

    case try_cholesky_times(cov, eps) do
      {:ok, result} ->
        result

      :error ->
        diag = diagonal(cov)
        mean_abs = Enum.reduce(diag, 0.0, &(abs(&1) + &2)) / length(diag)
        retry_shift = max(mean_abs, @jitter) * @jitter + @jitter * 1000.0

        case cov |> add_diagonal(retry_shift) |> try_cholesky_times(eps) do
          {:ok, result} -> result
          :error -> scale(:math.sqrt(max(retry_shift, @jitter)), eps)
        end
    end
  end

  # Right-looking factorisation of the lower triangle. `sums` holds the running
  # `sum_k l_ik l_jk`, kept apart from `a` because Nx subtracts the finished
  # sum once. The product with `eps` is accumulated column by column.
  defp try_cholesky_times(a, eps) do
    lower = a |> Enum.with_index(1) |> Enum.map(fn {row, i} -> Enum.take(row, i) end)
    sums = Enum.map(lower, &zeros/1)
    cholesky_loop(lower, sums, eps, zeros(eps), [])
  end

  defp cholesky_loop([], [], [], [], done), do: {:ok, Enum.reverse(done)}

  defp cholesky_loop([[a] | a_rows], [[s] | s_rows], [e | eps], [acc | accs], done) do
    pivot2 = a - s

    if pivot2 < 0.0 do
      :error
    else
      pivot = :math.sqrt(pivot2)
      {column, a_tails} = cholesky_column(a_rows, s_rows, pivot + @cholesky_eps)
      s_tails = cholesky_sums(s_rows, column, column)
      done = [flush(pivot) * e + acc | done]
      cholesky_loop(a_tails, s_tails, eps, cholesky_product(column, e, accs), done)
    end
  end

  defp cholesky_column([[a | a_tail] | as], [[s | _] | ss], d) do
    {column, tails} = cholesky_column(as, ss, d)
    {[(a - s) / d | column], [a_tail | tails]}
  end

  defp cholesky_column([], [], _d), do: {[], []}

  defp cholesky_sums([[_ | s_tail] | ss], [l | ls], column),
    do: [cholesky_sum_row(s_tail, l, column) | cholesky_sums(ss, ls, column)]

  defp cholesky_sums([], [], _column), do: []

  defp cholesky_sum_row([s | ss], l, [c | cs]), do: [l * c + s | cholesky_sum_row(ss, l, cs)]
  defp cholesky_sum_row([], _l, _column), do: []

  defp cholesky_product([l | ls], e, [acc | accs]),
    do: [flush(l) * e + acc | cholesky_product(ls, e, accs)]

  defp cholesky_product([], _e, []), do: []

  defp flush(x) when abs(x) <= @cholesky_eps, do: 0.0
  defp flush(x), do: x

  # ---------------------------------------------------------------------------
  # Tensor conversion
  # ---------------------------------------------------------------------------

  defp finite(tensor) do
    [value] = finite_list(tensor)
    value
  end

  defp finite_list(tensor), do: tensor |> Nx.to_flat_list() |> check_finite()

  defp check_finite(values) do
    if Enum.all?(values, &is_float/1), do: values, else: throw(:host_kernel_unsupported)
  end

  defp finite_rows(tensor),
    do: tensor |> finite_list() |> Enum.chunk_every(Nx.axis_size(tensor, 1))

  # Callers may pass scalars for a one-dimensional state; leave those to Nx.
  defp square_rows(tensor, n) do
    if Nx.shape(tensor) == {n, n}, do: finite_rows(tensor), else: throw(:host_kernel_unsupported)
  end

  # The `{n, n}` slices of a `{t, n, n}` stack as rows of floats, last first.
  defp matrices_reversed(ps, n) do
    size = n * n * 8
    binary = Nx.to_binary(ps)

    for i <- (Nx.axis_size(ps, 0) - 1)..0//-1 do
      binary
      |> binary_part(i * size, size)
      |> Nx.from_binary(@f64)
      |> Nx.reshape({n, n})
      |> finite_rows()
    end
  end

  defp floats(values), do: for(v <- values, into: <<>>, do: <<v::float-64-native>>)
  defp rows_binary(rows), do: for(row <- rows, v <- row, into: <<>>, do: <<v::float-64-native>>)

  defp vector(values), do: values |> floats() |> Nx.from_binary(@f64)

  defp tensor(chunks, shape),
    do: chunks |> IO.iodata_to_binary() |> Nx.from_binary(@f64) |> Nx.reshape(shape)
end
