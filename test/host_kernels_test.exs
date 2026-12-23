defmodule BstsNx.HostKernelsTest do
  # The host kernels claim bit-identical output to the defn kernels, so these
  # tests compare raw tensors with `==`, not within a tolerance.
  use ExUnit.Case, async: true

  alias BstsNx.{Components, HostKernels, KalmanFilter, ObservationSchedule, Smoother}

  @f64 {:f, 64}
  @nan :nan

  setup do
    :rand.seed(:exsss, {4, 5, 6})
    :ok
  end

  defp f64(value), do: Nx.tensor(value, type: @f64)
  defp host!(fun), do: HostKernels.run([], fun, fn -> flunk("host kernel declined") end)
  defp evaluator_only?, do: Nx.Defn.default_options()[:compiler] in [nil, Nx.Defn.Evaluator]
  defp binary?, do: match?({Nx.BinaryBackend, _}, Nx.default_backend())

  defp observations(t) do
    1..t
    |> Enum.map(&if(rem(&1, 7) == 3, do: @nan, else: 10.0 + :rand.normal() * 2))
    |> f64()
  end

  if System.get_env("BSTS_NX_TEST_BACKEND", "native") == "native" do
    describe "scalar kernels" do
      for {name, f, q, r} <- [
            {"local level", 1.0, 0.3, 0.8},
            {"damped", 0.83, 0.01, 2.0},
            {"no process noise", 1.0, 0.0, 1.0},
            {"no noise at all", 1.0, 0.0, 0.0}
          ],
          t <- [1, 2, 40] do
        test "match defn: #{name}, t = #{t}" do
          t = unquote(t)
          [f, q, r, x0] = Enum.map([unquote(f), unquote(q), unquote(r), 9.0], &f64/1)
          p0 = f64(if unquote(r) == 0.0, do: 0.0, else: 1.7)
          h = f64(for _ <- 1..t, do: Enum.random([0.0, 1.0, :rand.normal()]))
          obs = observations(t)
          key = Nx.Random.key(t)

          {xs, ps} = filtered = KalmanFilter.filter_defn_vec(obs, f, h, q, r, x0, p0)

          assert host!(fn -> HostKernels.filter_scalar(obs, f, h, q, r, x0, p0) end) == filtered

          assert host!(fn -> HostKernels.rts_scalar(xs, ps, f, q) end) ==
                   Smoother.rts_defn_impl(xs, ps, f, q)

          assert host!(fn -> HostKernels.simulate_scalar(xs, ps, f, q, key) end) ==
                   Smoother.simulate_from_filtered_defn_impl(xs, ps, f, q, key)
        end
      end
    end

    describe "matrix kernels" do
      defp level(_t), do: Components.local_level_spec(initial_state: 10.0, var_level: 0.4)

      defp trend(_t),
        do:
          Components.local_linear_trend_spec(initial_level: 10.0, var_level: 0.4, var_slope: 0.02)

      # Zero process noise on all but one seasonal state: singular covariances,
      # which exercise the Cholesky retry and fallback branches.
      defp trend_seasonal(t),
        do: Components.compose_specs(trend(t), Components.seasonal_spec(7, var_season: 0.1))

      defp trend_regression(t) do
        x = for _ <- 1..t, do: [:rand.normal(), :rand.normal(), 0.0]
        Components.compose_specs(trend(t), Components.regression_spec(x))
      end

      for spec_fun <- [:level, :trend, :trend_seasonal, :trend_regression], t <- [1, 2, 25] do
        test "match defn: #{spec_fun}, t = #{t}" do
          t = unquote(t)
          spec = unquote(spec_fun)(t)
          n = Nx.axis_size(spec.f, 0)
          f = Nx.as_type(spec.f, @f64)
          q = spec.q_specs |> BstsNx.Validation.fixed_q_matrix(n) |> Nx.as_type(@f64)
          x0 = spec.x0 |> Nx.flatten() |> Nx.as_type(@f64)
          p0 = Nx.as_type(spec.p0, @f64)
          r = f64(0.9)
          obs = observations(t)
          key = Nx.Random.key(t)

          h =
            spec.h
            |> ObservationSchedule.from_model_spec(t, n)
            |> ObservationSchedule.tensor(t)
            |> Nx.squeeze(axes: [1])
            |> Nx.as_type(@f64)

          {xs, ps} = filtered = KalmanFilter.filter_defn_multi_impl(obs, f, h, q, r, x0, p0)

          assert host!(fn -> HostKernels.filter_matrix(obs, f, h, q, r, x0, p0) end) == filtered

          assert host!(fn -> HostKernels.rts_matrix(xs, ps, f, q) end) ==
                   Smoother.rts_defn_matrix_impl(xs, ps, f, q)

          assert host!(fn -> HostKernels.simulate_matrix(xs, ps, f, q, key) end) ==
                   Smoother.simulate_from_filtered_defn_matrix_impl_solve(xs, ps, f, q, key)
        end
      end

      test "match defn on dense, badly scaled covariances that force row swaps" do
        n = 5

        random = fn scale ->
          f64(for _ <- 1..n, do: for(_ <- 1..n, do: scale * :rand.normal()))
        end

        for scale <- [1.0e-7, 1.0, 1.0e4] do
          f = random.(1.0)
          q = random.(scale)
          xs = f64(for _ <- 1..6, do: for(_ <- 1..n, do: :rand.normal()))

          # Not positive definite: covers both failed-Cholesky branches.
          ps = Nx.stack(for _ <- 1..6, do: random.(scale) |> then(&Nx.add(&1, Nx.transpose(&1))))
          key = Nx.Random.key(8)

          assert host!(fn -> HostKernels.simulate_matrix(xs, ps, f, q, key) end) ==
                   Smoother.simulate_from_filtered_defn_matrix_impl_solve(xs, ps, f, q, key)

          assert host!(fn -> HostKernels.rts_matrix(xs, ps, f, q) end) ==
                   Smoother.rts_defn_matrix_impl(xs, ps, f, q)
        end
      end
    end

    describe "falling back to defn" do
      test "non-finite parameters keep the defn result" do
        obs = f64([1.0, 2.0, 3.0])
        ones = f64([1.0, 1.0, 1.0])

        for q <- [f64(:infinity), f64(:nan)] do
          assert KalmanFilter.filter_defn(obs, f64(1.0), 1.0, q, f64(1.0), f64(0.0), f64(1.0)) ==
                   KalmanFilter.filter_defn_vec(
                     obs,
                     f64(1.0),
                     ones,
                     q,
                     f64(1.0),
                     f64(0.0),
                     f64(1.0)
                   )
        end
      end

      test "a host arithmetic error or declined input reruns the defn" do
        assert HostKernels.run([], fn -> 1.0e200 * hd([1.0e200]) end, fn -> :defn end) == :defn
        decline = fn -> throw(:host_kernel_unsupported) end
        assert HostKernels.run([], decline, fn -> :defn end) == :defn
      end

      test "the near-zero gain cutoff matches at its boundary" do
        one = f64(1.0)
        zero = f64(0.0)

        for q <- [1.0e-15, 1.00000001e-15, 0.999999e-15, 1.1e-15] do
          args = [f64([1.0, 2.0]), one, f64([1.0, 1.0]), f64(q), zero, zero, zero]
          defn = apply(KalmanFilter, :filter_defn_vec, args)
          assert host!(fn -> apply(HostKernels, :filter_scalar, args) end) == defn

          ps = f64([0.0, 0.0])
          key = Nx.Random.key(2)

          assert host!(fn -> HostKernels.rts_scalar(ps, ps, one, f64(q)) end) ==
                   Smoother.rts_defn_impl(ps, ps, one, f64(q))

          assert host!(fn -> HostKernels.simulate_scalar(ps, ps, one, f64(q), key) end) ==
                   Smoother.simulate_from_filtered_defn_impl(ps, ps, one, f64(q), key)

          eye = Nx.eye(1, type: @f64)
          m = f64([[0.0]])
          h = f64([[1.0], [1.0]])
          args = [f64([1.0, 2.0]), eye, h, f64([[q]]), zero, f64([0.0]), m]

          assert host!(fn -> apply(HostKernels, :filter_matrix, args) end) ==
                   apply(KalmanFilter, :filter_defn_multi_impl, args)
        end
      end

      test "plain-number parameters give the defn result through the public functions" do
        [f, q] = Enum.map([0.83, 0.01], &Nx.tensor/1)
        xs = f64(for _ <- 1..20, do: :rand.normal())
        ps = f64(for _ <- 1..20, do: 0.1 + :rand.uniform())
        key = Nx.Random.key(3)

        assert Smoother.rts_defn(xs, ps, 0.83, 0.01) == Smoother.rts_defn_impl(xs, ps, f, q)

        assert Smoother.simulate_from_filtered_defn(xs, ps, 0.83, 0.01, key) ==
                 Smoother.simulate_from_filtered_defn_impl(xs, ps, f, q, key)

        xs = Nx.new_axis(xs, 1)
        ps = Nx.reshape(ps, {20, 1, 1})
        [f, q] = Enum.map([f, q], &Nx.reshape(&1, {1, 1}))

        assert Smoother.simulate_from_filtered_defn_matrix(xs, ps, f, q, key) ==
                 Smoother.simulate_from_filtered_defn_matrix_impl_solve(xs, ps, f, q, key)
      end

      test "vectorized keys still draw one trajectory each" do
        keys = Nx.Random.key(7) |> Nx.Random.split(parts: 2) |> Nx.vectorize(:draw)

        {scalar, _} =
          Smoother.simulate_from_filtered_defn(f64([0.0]), f64([1.0]), 1.0, 0.1, keys)

        {matrix, _} =
          Smoother.simulate_from_filtered_defn_matrix(
            f64([[0.0]]),
            f64([[[1.0]]]),
            f64([[1.0]]),
            f64([[0.1]]),
            keys
          )

        assert scalar.vectorized_axes == [draw: 2]
        assert matrix.vectorized_axes == [draw: 2]
      end

      test "axis names and mixed input types keep the defn result" do
        named = Nx.tensor([[0.0]], type: @f64, names: [:time, :state])
        one = f64([[1.0]])
        {means, _} = Smoother.rts_defn_matrix(named, f64([[[1.0]]]), one, one)
        assert means.names == [nil, :state]

        xs = f64([0.0, 0.0])
        ps = Nx.tensor([1.0, 1.0], type: {:f, 32})
        key = Nx.Random.key(7)

        assert Smoother.simulate_from_filtered_defn(xs, ps, 1.0, 1.0e-9, key) ==
                 Smoother.simulate_from_filtered_defn_impl(
                   xs,
                   ps,
                   Nx.tensor(1.0),
                   Nx.tensor(1.0e-9),
                   key
                 )
      end

      test "f32 series stay on the defn path" do
        host = fn -> flunk("must not run") end
        assert HostKernels.run([Nx.tensor(1.0, type: {:f, 32})], host, fn -> :defn end) == :defn
      end
    end

    test "this lane runs the configuration the host kernels serve" do
      assert evaluator_only?() and binary?()
    end
  end
end
