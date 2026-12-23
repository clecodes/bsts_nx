defmodule BstsNx.ForwardBatchTest do
  use ExUnit.Case, async: true

  alias BstsNx.{Forward, Utils}

  defp scalar_samples(n, seed) do
    :rand.seed(:exsss, {seed, 2, 3})

    for _ <- 1..n do
      %{
        states: [Nx.tensor(:rand.normal()), Nx.tensor(:rand.normal() * 3.0)],
        process_var: Nx.tensor(:rand.uniform() * 2.0),
        obs_var: if(:rand.uniform() < 0.2, do: -0.5, else: :rand.uniform())
      }
    end
  end

  defp structured_samples(n, seed) do
    :rand.seed(:exsss, {seed, 5, 7})

    for _ <- 1..n do
      %{
        states: [Nx.tensor([[:rand.normal()], [:rand.normal()]])],
        q_matrix: Nx.tensor([[:rand.uniform(), 0.0], [0.0, :rand.uniform() * 0.1]]),
        obs_var: Nx.tensor(:rand.uniform())
      }
    end
  end

  defp scalar_reference(samples, steps, base_key, gap) do
    keys = Nx.Random.split(base_key, parts: length(samples))

    samples
    |> Enum.with_index()
    |> Enum.map(fn {s, i} ->
      Forward.scalar_trajectory(
        List.last(s.states),
        s.process_var,
        s.obs_var,
        steps,
        Utils.split_key_at(keys, i),
        gap_steps: gap
      )
    end)
  end

  defp structured_reference(samples, f, h, base_key, gap) do
    keys = Nx.Random.split(base_key, parts: length(samples))

    samples
    |> Enum.with_index()
    |> Enum.map(fn {s, i} ->
      Forward.structured_trajectory(
        List.last(s.states),
        f,
        h,
        s.q_matrix,
        s.obs_var,
        Utils.split_key_at(keys, i),
        gap_steps: gap
      )
    end)
  end

  # Bit-identical on the BinaryBackend. A compiler fuses the batched and the
  # per-sample programs differently, which can move the last bits.
  defp assert_same_draws(actual, expected) do
    if Nx.Defn.default_options()[:compiler] in [nil, Nx.Defn.Evaluator] do
      assert actual == expected
    else
      assert Enum.map(actual, &length/1) == Enum.map(expected, &length/1)

      for {a, e} <- Enum.zip(List.flatten(actual), List.flatten(expected)) do
        assert_in_delta a, e, 1.0e-12 * max(abs(e), 1.0)
      end
    end
  end

  describe "scalar batching" do
    for gap <- [0, 3], steps <- [1, 5], seed <- [1, 17, 99] do
      test "matches per-sample path gap=#{gap} steps=#{steps} seed=#{seed}" do
        samples = scalar_samples(7, unquote(seed))
        key = Nx.Random.key(unquote(seed))

        assert_same_draws(
          Forward.scalar_trajectories_for_samples(samples, unquote(steps), key,
            gap_steps: unquote(gap)
          ),
          scalar_reference(samples, unquote(steps), key, unquote(gap))
        )
      end
    end

    test "steps == 0 gives empty rows and no samples gives empty list" do
      samples = scalar_samples(3, 4)
      key = Nx.Random.key(4)

      assert Forward.scalar_trajectories_for_samples(samples, 0, key, gap_steps: 2) ==
               [[], [], []]

      assert Forward.scalar_trajectories_for_samples([], 3, key) == []
    end

    test "posterior_scalar_trajectories matches reference" do
      samples = scalar_samples(5, 8)
      key = Nx.Random.key(8)

      assert_same_draws(
        Forward.posterior_scalar_trajectories(samples, 4, key),
        scalar_reference(samples, 4, key, 0)
      )
    end
  end

  test "matches the per-sample path across evaluator batch boundaries" do
    samples = scalar_samples(35, 6)
    key = Nx.Random.key(6)

    assert_same_draws(
      Forward.scalar_trajectories_for_samples(samples, 4, key),
      scalar_reference(samples, 4, key, 0)
    )
  end

  test "a NaN variance raises instead of producing a NaN forecast" do
    [sample | rest] = scalar_samples(3, 9)
    broken = %{sample | process_var: Nx.Constants.nan({:f, 64})}

    assert_raise ArgumentError, ~r/process_var must be finite/, fn ->
      Forward.scalar_trajectories_for_samples([broken | rest], 4, Nx.Random.key(9))
    end
  end

  describe "structured batching" do
    f = [[1.0, 1.0], [0.0, 1.0]]

    for gap <- [0, 2], seed <- [2, 31, 123] do
      test "matches per-sample path gap=#{gap} seed=#{seed}" do
        f = Nx.tensor(unquote(f))
        h = [Nx.tensor([[1.0, 0.0]]), Nx.tensor([[1.0, 0.5]]), Nx.tensor([[0.0, 1.0]])]
        samples = structured_samples(6, unquote(seed))
        key = Nx.Random.key(unquote(seed))

        assert_same_draws(
          Forward.structured_trajectories_for_samples(samples, f, h, key,
            gap_steps: unquote(gap)
          ),
          structured_reference(samples, f, h, key, unquote(gap))
        )
      end
    end

    test "empty schedule and posterior wrapper" do
      f = Nx.tensor(unquote(f))
      samples = structured_samples(3, 5)
      key = Nx.Random.key(5)
      h = [Nx.tensor([[1.0, 0.0]]), Nx.tensor([[1.0, 1.0]])]

      assert Forward.structured_trajectories_for_samples(samples, f, [], key) == [[], [], []]

      assert_same_draws(
        Forward.posterior_structured_trajectories(samples, %{f: f}, h, key),
        structured_reference(samples, f, h, key, 0)
      )
    end
  end
end
