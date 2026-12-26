# Exploratory: when do the main arm's false alarms fire, and on what dates?
# Written after seeing the results, so it suggests causes and proves none.
#
#     MIX_ENV=test mix run bench/placebo_audit/explore.exs bench/results/<file>.jsonl
Code.require_file("placebo_audit.ex", __DIR__)
Logger.configure(level: :error)

[path] = System.argv()

{windows, _} = Path.join(__DIR__, "series.csv") |> PlaceboAudit.load() |> PlaceboAudit.windows()
windows = Map.new(windows, &{&1.id, &1})

alarms =
  path
  |> File.stream!()
  |> Stream.map(&JSON.decode!/1)
  |> Stream.filter(&(&1["model"] == "careful" and &1["world"] == "real" and &1["false_alarm"]))
  |> Enum.map(fn row ->
    window = Map.fetch!(windows, row["id"])
    {pre, post, _} = PlaceboAudit.standardise(window.values)
    spec = PlaceboAudit.fitted_spec(:careful, pre, %{q: row["q"], obs_var: row["obs_var"]})

    plan = %{
      adjusted_z: row["adjusted_z"],
      looks: Enum.map(1..28, &%{look: &1}),
      pre_count: length(pre)
    }

    last = BstsNx.ExperimentPlanner.monitor(pre, post, spec, plan).looks |> List.last()
    date = Date.add(window.intervention, last.look - 1)
    %{id: row["id"], day: last.look, date: date, z: last.effect / last.sd}
  end)
  |> Enum.sort_by(& &1.day)

for alarm <- alarms do
  z = :erlang.float_to_binary(alarm.z, decimals: 1)
  IO.puts("day #{String.pad_leading("#{alarm.day}", 2)}  #{alarm.date}  z #{z}  #{alarm.id}")
end

IO.puts(
  "\nalarms by week of monitoring: #{inspect(Enum.frequencies_by(alarms, &div(&1.day - 1, 7)))}"
)
