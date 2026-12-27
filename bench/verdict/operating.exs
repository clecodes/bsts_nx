# How often the pass rules pass, for methods whose quality is known.
#
#     MIX_ENV=test mix run bench/verdict/operating.exs [repetitions]
#
# Windows are drawn from a Gaussian toy, not from BstsNx fits, and scored by the
# same code as the real run. Series differ in noise, and every window of a
# series shares its mismatch and bias, so that series are the unit of evidence.
Code.require_file("verdict_study.ex", __DIR__)

repetitions =
  case System.argv() do
    [count] -> String.to_integer(count)
    [] -> 100
  end

# `mismatch` is the true sd of the error over the model's sd, per series.
# `backtests_see` says whether past blocks show that mismatch too.
worlds = [
  {"correct model", %{mismatch: fn _ -> 1.0 end, bias: 0.0, backtests_see: true}},
  # As on series.csv: most series have wide intervals, a few narrow ones.
  {"mixed real series",
   %{mismatch: fn z -> 0.8 * :math.exp(0.35 * z) end, bias: 0.3, backtests_see: true}},
  {"sd half the truth, unseen", %{mismatch: fn _ -> 2.0 end, bias: 0.0, backtests_see: false}}
]

normals = fn count, rand ->
  Enum.map_reduce(1..count, rand, fn _, r -> :rand.normal_s(r) end)
end

simulate = fn world, seed ->
  Enum.flat_map_reduce(1..41, :rand.seed_s(:exsss, seed), fn index, rand ->
    {[a, b, c], rand} = normals.(3, rand)
    # Model sd of the 28-day mean, in log units, with about the median and
    # spread seen on series.csv.
    sd = 0.084 * :math.exp(0.65 * a)
    mismatch = world.mismatch.(b)
    bias = world.bias * c
    seen = if world.backtests_see, do: mismatch, else: 1.0
    name = if index <= 12, do: "npm_#{index}", else: "wikipedia_#{index}"

    Enum.map_reduce(1..32, rand, fn _, rand ->
      {noise, rand} = normals.(11, rand)
      {blocks, [year, post, naive]} = Enum.split(noise, 8)
      scores = Enum.map(blocks, &(seen * &1 + bias))
      error = sd * (mismatch * post + bias)

      {%{
         "series" => name,
         "change_date" => "2025-01-01",
         "history_reason" => nil,
         "outcome_reason" => nil,
         "scores" => scores,
         "errors" => Enum.map(scores, &(&1 * sd)),
         "year_score" => seen * year + bias,
         "sd" => sd,
         "estimate" => error,
         "half" => 2.306 * sd,
         # A plain pre/post difference is noisier than a forecast.
         "naive" => sd * mismatch * 1.5 * naive + error
       }, rand}
    end)
  end)
  |> elem(0)
end

for m <- [0.10, 0.20], {label, world} <- worlds do
  results =
    1..repetitions
    |> Task.async_stream(
      fn seed -> VerdictStudy.verdict(simulate.(world, seed), %{}, 200, m) end,
      max_concurrency: 2,
      timeout: :infinity
    )
    |> Enum.map(fn {:ok, result} -> result end)

  share = fn count -> "#{Float.round(100.0 * count / repetitions, 1)}%" end
  outcomes = Enum.frequencies_by(results, &elem(&1, 0))

  IO.puts("#{label} (#{repetitions} repetitions, smallest effect #{m})")

  for outcome <- [:pass, :fail, :inconclusive],
      do: IO.puts("  #{outcome}: #{share.(Map.get(outcomes, outcome, 0))}")

  results
  |> Enum.flat_map(&elem(&1, 1))
  |> Enum.group_by(& &1.rule)
  |> Enum.each(fn {rule, checks} ->
    IO.puts("    #{rule} holds: #{share.(Enum.count(checks, & &1.holds))}")
  end)
end
