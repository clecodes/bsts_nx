# How many gate decisions and verdicts change between two runs of run.exs that
# differ only in VD_SEED, and how much the fitted sd moves.
#
#     MIX_ENV=test mix run bench/verdict/flips.exs RESULTS.jsonl OTHER_SEED.jsonl
Code.require_file("verdict_study.ex", __DIR__)

[first, second] = System.argv()
load = fn path -> path |> File.stream!() |> Enum.map(&JSON.decode!/1) end
other = Map.new(load.(second), &{{&1["series"], &1["change_date"]}, &1})
pairs = for a <- load.(first), b = other[{a["series"], a["change_date"]}], do: {a, b}
IO.puts("#{length(pairs)} windows paired")

for m <- [0.10, 0.20] do
  judged =
    for {a, b} <- pairs,
        arm <- VerdictStudy.arms(),
        x = VerdictStudy.judge(a, arm, m, %{}),
        y = VerdictStudy.judge(b, arm, m, %{}),
        x.eligible or y.eligible,
        do: {x, y}

  eligibility = Enum.count(judged, fn {x, y} -> x.eligible != y.eligible end)
  verdicts = Enum.count(judged, fn {x, y} -> x.verdict != y.verdict end)

  both =
    Enum.count(judged, fn {x, y} -> x.eligible and y.eligible and x.verdict != y.verdict end)

  IO.puts(
    "smallest effect #{m}: #{length(judged)} window-arms eligible in either run; " <>
      "eligibility differs in #{eligibility}, verdict in #{verdicts}, " <>
      "#{both} of them eligible in both"
  )
end

ratios =
  for({a, b} <- pairs, a["sd"] && b["sd"], do: b["sd"] / a["sd"]) |> Enum.sort()

at = fn share -> Float.round(Enum.at(ratios, floor(share * (length(ratios) - 1))), 3) end
IO.puts("sd ratio, 5th, 50th and 95th percentile: #{at.(0.05)}, #{at.(0.5)}, #{at.(0.95)}")
