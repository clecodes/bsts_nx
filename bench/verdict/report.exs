# Scores the windows written by run.exs against the rules in DESIGN.md.
#
#     MIX_ENV=test mix run bench/verdict/report.exs RESULTS.jsonl
#
#   VD_FLOOR  least inflation of the interval (default 1.0; development only)
#   VD_CMAX   largest inflation before declining (default 1.5; development only)
Code.require_file("verdict_study.ex", __DIR__)

[path] = System.argv()
rows = path |> File.stream!() |> Enum.map(&JSON.decode!/1)

settings =
  for {name, key} <- [{"VD_FLOOR", :min_inflation}, {"VD_CMAX", :max_inflation}],
      value = System.get_env(name),
      into: %{} do
    {number, ""} = Float.parse(value)
    {key, number}
  end

percent = fn
  nil -> "-"
  rate -> "#{Float.round(100.0 * rate, 1)}%"
end

show = fn
  %{rate: nil} ->
    "- (0)"

  %{interval: [low, high]} = rate ->
    counts =
      if rate[:total], do: " #{rate.hits}/#{rate.total}, #{rate.series} series", else: ""

    "#{percent.(rate.rate)} [#{percent.(low)}, #{percent.(high)}]#{counts}"
end

overview = fn label, rows, m ->
  if rows != [] do
    s = VerdictStudy.summary(rows, m, settings, 1000)

    IO.puts(
      "  #{String.pad_trailing(label, 26)} windows #{s.windows}, eligible #{s.eligible} " <>
        "(#{s.eligible_series} series), coverage #{percent.(s.coverage.rate)}, " <>
        "hard wrong share #{percent.(s.hard_wrong_share.rate)}"
    )
  end
end

IO.puts("settings #{inspect(settings)}; #{length(rows)} windows from #{path}")

for m <- [0.10, 0.05, 0.20] do
  s = VerdictStudy.summary(rows, m, settings)
  decides = if m == 0.10, do: " (decides)", else: " (reported only)"

  IO.puts("\nSmallest effect #{percent.(m)}#{decides}")
  IO.puts("  windows #{s.windows} from #{s.series} series; eligible #{s.eligible}")
  IO.puts("  gate passes          #{show.(s.gate_passes)}")
  IO.puts("  coverage at no lift  #{show.(s.coverage)}")
  IO.puts("  hard-arm wrong share #{show.(s.hard_wrong_share)}")
  IO.puts("  minus naive          #{show.(s.against_naive)}")

  for arm <- VerdictStudy.arms() do
    a = s.arms[arm]
    IO.puts("  lift #{arm}m")
    IO.puts("    wrong rate   #{show.(a.wrong_rate)}")
    IO.puts("    wrong share  #{show.(a.wrong_share)}")
    IO.puts("    decline rate #{show.(a.decline_rate)}")
    IO.puts("    verdicts #{inspect(a.verdicts)}")
  end

  IO.puts("  declines at no lift, by reason #{inspect(s.arms[0.0].declines)}")
end

{outcome, rules} = VerdictStudy.verdict(rows, settings)
IO.puts("\nPass rules at 10%: #{outcome}")
for rule <- rules, do: IO.puts("  #{rule.rule}: #{if rule.holds, do: "holds", else: "FAILS"}")

# Every window with a fit, whatever the gate said.
measured = Enum.filter(rows, & &1["estimate"])

covered =
  Enum.count(measured, fn row ->
    rms = :math.sqrt(Enum.sum_by(row["scores"], &(&1 * &1)) / length(row["scores"]))
    abs(row["estimate"]) <= max(Map.get(settings, :min_inflation, 1.0), rms) * row["half"]
  end)

IO.puts("\nCoverage with the gate ignored: #{covered} of #{length(measured)}")

for m <- [0.10, 0.20] do
  IO.puts("\nReadouts at #{percent.(m)}")
  zero = fn row -> VerdictStudy.judge(row, 0.0, m, settings) end

  IO.puts("\nBy family")
  families = Enum.group_by(rows, &VerdictStudy.family(&1["series"]))
  for {family, rows} <- Enum.sort(families), do: overview.(family, rows, m)

  IO.puts("Leaving one family out")

  for {family, _} <- Enum.sort(families) do
    overview.(
      "without #{family}",
      Enum.reject(rows, &(VerdictStudy.family(&1["series"]) == family)),
      m
    )
  end

  IO.puts("Change date in 2026")
  overview.("2026", Enum.filter(rows, &(&1["change_date"] >= "2026")), m)

  IO.puts("Wrong answers with no lift, by month of the change date")

  rows
  |> Enum.group_by(&String.slice(&1["change_date"], 5, 2))
  |> Enum.sort()
  |> Enum.each(fn {month, rows} ->
    results = rows |> Enum.map(zero) |> Enum.filter(& &1.eligible)
    wrong = Enum.count(results, &(VerdictStudy.score(0.0, &1.verdict) == :wrong))
    missed = Enum.count(results, &(&1.covers == false))
    IO.puts("  #{month}: wrong #{wrong}, interval misses zero #{missed}, of #{length(results)}")
  end)

  # Coverage by how much the backtests widened the interval, and by how far the
  # history was inside the detectable limit.
  IO.puts("Coverage with no lift, by inflation and by margin U/d")

  eligible =
    for row <- rows, result = zero.(row), result.eligible, is_boolean(result.covers) do
      rms = :math.sqrt(Enum.sum_by(row["scores"], &(&1 * &1)) / length(row["scores"]))
      inflation = max(Map.get(settings, :min_inflation, 1.0), rms)
      needed = (2.306 + 0.842) * inflation * row["sd"]
      {rms, :math.log(1.0 + m) / needed, result.covers}
    end

  bands = fn label, edges, value ->
    for [low, high] <- Enum.chunk_every(edges, 2, 1, :discard) do
      band = Enum.filter(eligible, &(value.(&1) >= low and value.(&1) < high))
      covered = Enum.count(band, &elem(&1, 2))

      if band != [] do
        IO.puts(
          "  #{label} #{low} to #{high}: #{percent.(covered / length(band))} of #{length(band)}"
        )
      end
    end
  end

  bands.("rms score", [0.0, 0.8, 1.0, 1.25, 1.5, 2.0], &elem(&1, 0))
  bands.("margin", [1.0, 1.25, 1.5, 2.0, 1.0e9], &elem(&1, 1))
end
