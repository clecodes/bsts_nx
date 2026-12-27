# Run from the repository root:
#
#     mix run examples/place_study.exs
#
# A chain has 12 stores and will change something at two of them. Before the
# change: how small an effect could the data detect? After it: how large was the
# effect? The sales are synthetic, with a 10% rise planted at the two stores, so
# the estimate can be compared with the truth.

alias BstsNx.PlaceStudy

changed = ["store 01", "store 02"]
first = ~D[2025-01-06]
change_date = ~D[2026-07-06]
weeks = 4
true_effect = 0.10

days = Date.diff(change_date, first) + 7 * weeks
weekday_factors = {0.85, 0.85, 0.9, 1.0, 1.25, 1.4, 1.1}

# Movement that all the stores share, such as weather: it fades over a few days.
{shared, rand} =
  Enum.map_reduce(1..days, {0.0, :rand.seed_s(:exsss, 2026)}, fn _, {level, rand} ->
    {noise, rand} = :rand.normal_s(rand)
    level = 0.8 * level + 0.05 * noise
    {level, {level, rand}}
  end)
  |> then(fn {shared, {_level, rand}} -> {shared, rand} end)

{places, _rand} =
  Enum.map_reduce(1..12, rand, fn number, rand ->
    name = "store " <> String.pad_leading(Integer.to_string(number), 2, "0")
    size = 200 + 40 * number

    {sales, rand} =
      shared
      |> Enum.with_index()
      |> Enum.map_reduce(rand, fn {movement, day}, rand ->
        {noise, rand} = :rand.normal_s(rand)
        date = Date.add(first, day)
        changed? = name in changed and Date.compare(date, change_date) != :lt
        lift = if changed?, do: 1 + true_effect, else: 1.0
        weekday = elem(weekday_factors, Date.day_of_week(date) - 1)
        {{date, round(size * weekday * lift * :math.exp(movement + 0.08 * noise))}, rand}
      end)

    {{name, Map.new(sales)}, rand}
  end)

places = Map.new(places)

percent = fn value ->
  sign = if value > 0, do: "+", else: ""
  sign <> :erlang.float_to_binary(100.0 * value, decimals: 1) <> "%"
end

IO.puts("Before the change: the smallest effect the data could detect")
IO.puts("  weeks      rise      fall")

# Data from the change date on is ignored, so this is what a plan made on the
# day before would have said.
for row <- PlaceStudy.plan(places, changed: changed, change_date: change_date) do
  if row.reason do
    IO.puts("  #{String.pad_leading("#{row.weeks}", 5)}  no answer: #{row.reason}")
  else
    [{"#{row.weeks}", 5}, {percent.(row.detectable_rise), 8}, {percent.(-row.detectable_fall), 8}]
    |> Enum.map_join("  ", fn {text, width} -> String.pad_leading(text, width) end)
    |> then(&IO.puts("  " <> &1))
  end
end

result = PlaceStudy.estimate(places, changed: changed, change_date: change_date, weeks: weeks)

IO.puts("\nAfter #{weeks} weeks")

if result.reason do
  IO.puts("  No estimate: #{result.reason}")
else
  IO.puts("  Estimated effect: #{percent.(result.effect)}")
  IO.puts("  95% range:        #{percent.(result.lower)} to #{percent.(result.upper)}")
  IO.puts("  Planted effect:   #{percent.(true_effect)}")
end
