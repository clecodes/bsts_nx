# Prints the placebo audit's verdict and tables from its results file.
#
#     mix run bench/placebo_audit/report.exs bench/results/<date>-placebo-audit.jsonl
Code.require_file("placebo_audit.ex", __DIR__)

[path] = System.argv()

rows =
  path
  |> File.stream!()
  |> Enum.map(fn line ->
    line |> JSON.decode!() |> Map.new(fn {key, value} -> {String.to_atom(key), value} end)
  end)

percent = fn value -> :erlang.float_to_binary(100.0 * value, decimals: 1) <> "%" end
decimal = fn value -> :erlang.float_to_binary(value * 1.0, decimals: 2) end
arm = fn model, world -> Enum.filter(rows, &(&1.model == model and &1.world == world)) end
main = arm.("careful", "real")

arms = [
  {"Main: careful model, real data", main},
  {"Reference: careful model, simulated data", arm.("careful", "simulated")},
  {"Default priors on rescaled logs, real data", arm.("defaults", "real")}
]

for {title, rows} <- arms, rows != [] do
  s = PlaceboAudit.summarise(rows)
  [low, high] = s.false_alarm_interval

  IO.puts("""

  #{title} (#{s.windows} windows, #{s.series} series)
    false alarms, daily checks, adjusted   #{percent.(s.false_alarm_rate)}  (95% interval #{percent.(low)} to #{percent.(high)}; target 5%)
    false alarms, daily checks, usual z    #{percent.(s.daily_unadjusted_rate)}  (planner predicted #{percent.(s.predicted_daily_rate)})
    false alarms, one check at day 28      #{percent.(s.final_only_rate)}  (target 5%)
    median z_rms by series                 #{decimal.(s.median_z_rms)}  (should be near 1)
    planted 10% lift detected              #{percent.(s.lift_detection_rate)}\
  """)
end

IO.puts(
  "\nStopping rules, main arm: #{inspect(PlaceboAudit.verdict(PlaceboAudit.summarise(main)))}"
)

source = fn row -> row.series |> String.split("_") |> hd() end

# Mid-December to early January falls in the four monitored weeks.
holiday? = fn row ->
  start = Date.from_iso8601!(row.intervention)
  Enum.any?(0..27, fn day -> (d = Date.add(start, day)).month == 12 and d.day in 20..31 end)
end

table = fn title, groups ->
  IO.puts("\n#{title}")

  for {name, rows} <- Enum.sort(groups) do
    IO.puts(
      "  #{String.pad_trailing(to_string(name), 24)}#{String.pad_leading(to_string(length(rows)), 4)} windows" <>
        "  alarms #{String.pad_leading(percent.(PlaceboAudit.rate(rows, :false_alarm)), 6)}" <>
        "  10% lift found #{String.pad_leading(percent.(PlaceboAudit.rate(rows, :lift_detected)), 6)}"
    )
  end
end

table.("Main arm by source", Enum.group_by(main, source))

table.(
  "Main arm by season",
  Enum.group_by(main, &if(holiday?.(&1), do: "includes 20-31 Dec", else: "other dates"))
)

table.("Main arm by series", Enum.group_by(main, & &1.series))
