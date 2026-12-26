# Prints the confirmation's verdict and tables from its results file.
#
#     mix run bench/placebo_audit/confirm_report.exs bench/results/<file>.jsonl
Code.require_file("placebo_audit.ex", __DIR__)

[path] = System.argv()

rows =
  path
  |> File.stream!()
  |> Enum.map(fn line ->
    line |> JSON.decode!() |> Map.new(fn {key, value} -> {String.to_atom(key), value} end)
  end)

percent = fn value ->
  String.pad_leading(:erlang.float_to_binary(100.0 * value, decimals: 1), 5) <> "%"
end

arm = fn arm, world -> Enum.filter(rows, &(&1.arm == arm and &1.world == world)) end

arms = [
  {"Unguarded, real", arm.("unguarded", "real")},
  {"Guarded, real", arm.("guarded", "real")},
  {"Guarded, holidays named, real", arm.("guarded_holidays", "real")},
  {"Guarded, simulated", arm.("guarded", "simulated")}
]

IO.puts("#{String.pad_trailing("", 32)}windows  false alarms  (95% interval)      10% lift found")

summaries =
  for {title, rows} <- arms do
    s = PlaceboAudit.summarise(rows)
    [low, high] = s.false_alarm_interval

    IO.puts(
      "#{String.pad_trailing(title, 32)}#{String.pad_leading("#{s.windows}", 7)}  " <>
        "#{percent.(s.false_alarm_rate)}        (#{percent.(low)} to #{percent.(high)})   #{percent.(s.lift_detection_rate)}"
    )

    s
  end

[old, new | _] = summaries

checks = [
  {"false alarm rate at most 10%", new.false_alarm_rate <= 0.10},
  {"lower than unguarded", new.false_alarm_rate < old.false_alarm_rate},
  {"loses at most 3 points of detection",
   old.lift_detection_rate - new.lift_detection_rate <= 0.03}
]

IO.puts("")
for {name, passed?} <- checks, do: IO.puts("  #{if passed?, do: "pass", else: "FAIL"}  #{name}")

pairs =
  Enum.zip(
    Enum.sort_by(arm.("unguarded", "real"), & &1.id),
    Enum.sort_by(arm.("guarded", "real"), & &1.id)
  )

true = Enum.all?(pairs, fn {a, b} -> a.id == b.id end)
fixed = Enum.count(pairs, fn {a, b} -> a.false_alarm and not b.false_alarm end)
added = Enum.count(pairs, fn {a, b} -> b.false_alarm and not a.false_alarm end)
IO.puts("\nPaired windows: #{fixed} false alarms removed, #{added} added")
