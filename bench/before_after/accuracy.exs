# Two accuracy checks. `run.sh` runs this same file against two commits.
#
#     mix run bench/before_after/accuracy.exs
alias BstsNx.{CausalImpact, SpotAttributor}

Logger.configure(level: :error)

# 14 overlapping spots with equal lift: each should be credited the same amount,
# whatever the seed.
obs = for i <- 0..59, do: if(i < 30, do: 56.0, else: 50.0)

counterfactual = %{
  mean: List.duplicate(48.0, 60),
  variance: List.duplicate(1.0, 60),
  obs_variance: 1.0
}

spots = for i <- 0..13, do: %{id: "s#{i}", window_start: i, window_end: i + 16}

for seed <- 1..5 do
  result = SpotAttributor.attribute(obs, spots, counterfactual, key: Nx.Random.key(seed))
  rows = if is_map(result), do: Map.fetch!(result, :attributions), else: result
  lift = &(Map.get(&1, :attributed_lift) || Map.fetch!(&1, :lift))
  IO.puts("SHAPLEY #{seed} " <> Enum.map_join(rows, ",", &to_string(Float.round(lift.(&1), 5))))
end

# Cumulative-effect standard deviation, against dense Gaussian conditioning that
# does not use the filter. Scalar AR(1) state, 12 points, 4 of them held out.
f = 0.8
q = 0.5
r = 1.0
p0 = 4.0
held_out = [7, 8, 9, 10]
obs = for i <- 0..11, do: :math.sin(i) * 2 + i * 0.1

result =
  CausalImpact.estimate_from_filter(obs, held_out, f: f, h: 1.0, q: q, r: r, x0: 0.0, p0: p0)

IO.puts("CUMULATIVE_SD library #{result.cumulative_effect.sd}")

prior_vars = 1..12 |> Enum.scan(p0, fn _, p -> f * f * p + q end)

sigma =
  Nx.tensor(
    for i <- 0..11 do
      for j <- 0..11, do: Enum.at(prior_vars, min(i, j)) * :math.pow(f, abs(i - j))
    end,
    type: {:f, 64}
  )

block = fn rows, cols ->
  sigma |> Nx.take(Nx.tensor(rows), axis: 0) |> Nx.take(Nx.tensor(cols), axis: 1)
end

kept = Enum.to_list(0..11) -- held_out
observed = Nx.add(block.(kept, kept), Nx.multiply(r, Nx.eye(length(kept), type: {:f, 64})))
cross = block.(held_out, kept)

conditional =
  Nx.subtract(
    block.(held_out, held_out),
    Nx.dot(cross, Nx.LinAlg.solve(observed, Nx.transpose(cross)))
  )

direct = :math.sqrt(Nx.to_number(Nx.sum(conditional)) + length(held_out) * r)
IO.puts("CUMULATIVE_SD direct #{direct}")
