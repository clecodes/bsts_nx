# Errors and uncertainty of BstsNx.PlaceStudy where nothing was changed.
#
#   MIX_ENV=test mix run bench/place_study/run.exs OUT.csv PANEL.csv...
#
# PANEL.csv has the columns series,date,value. Groups of 1, 3 and 5 places are
# drawn at random with a fixed seed (every place once for groups of 1, 20 groups
# otherwise). Each is judged at day 455 and every 28 days after, for 2, 4 and 8
# weeks. Writes one row per judgement.

alias BstsNx.PlaceStudy

[out | panels] = System.argv()
weeks = [2, 4, 8]
{fit, first_change, groups_per_size} = {182, 455, 20}

load = fn path ->
  rows =
    path
    |> File.stream!()
    |> Stream.drop(1)
    |> Enum.map(fn line ->
      [name, day, value] = line |> String.trim() |> String.split(",")
      {value, _} = Float.parse(value)
      {name, Date.from_iso8601!(day), value}
    end)

  {first, last} = rows |> Enum.map(&elem(&1, 1)) |> Enum.min_max_by(&Date.to_gregorian_days/1)
  length = Date.diff(last, first) + 1

  logs =
    rows
    |> Enum.group_by(&elem(&1, 0), fn {_, day, value} -> {day, value} end)
    |> Map.new(fn {name, values} -> {name, PlaceStudy.logs(Map.new(values), first, length)} end)

  {logs, length}
end

draw = fn
  names, 1, _panel ->
    Enum.map(names, &[&1])

  names, size, panel ->
    rand = :rand.seed_s(:exsss, {:erlang.phash2(panel), size, 1})

    {groups, _} =
      Enum.map_reduce(1..groups_per_size, rand, fn _, rand ->
        {keyed, rand} =
          Enum.map_reduce(names, rand, fn name, rand ->
            {u, rand} = :rand.uniform_s(rand)
            {{u, name}, rand}
          end)

        {keyed |> Enum.sort() |> Enum.take(size) |> Enum.map(&elem(&1, 1)) |> Enum.sort(), rand}
      end)

    groups
end

jobs =
  for path <- panels,
      panel = Path.basename(path, ".csv"),
      {logs, length} = load.(path),
      names = logs |> Map.keys() |> Enum.sort(),
      size <- [1, 3, 5],
      length(names) >= 2 * size + 3,
      {group, index} <- Enum.with_index(draw.(names, size, panel)) do
    {panel, logs, length, names, size, group, index}
  end

judge = fn {panel, logs, length, names, size, group, index} ->
  study = PlaceStudy.build(names -- group, group, logs)

  # The errors at a start do not depend on the change date, so compute them once.
  table =
    for start <- fit..(length - 14)//7, into: %{} do
      sides = [{study.changed, study.others} | study.placebos]

      {start,
       Enum.map(sides, fn {g, others} -> PlaceStudy.group_errors(g, others, start, weeks) end)}
    end

  for at <- first_change..(length - 14)//28,
      {week, i} <- Enum.with_index(weeks),
      at + 7 * week <= length do
    past = for start <- (at - 7 * week)..fit//-7, do: Enum.map(table[start], &Enum.at(&1, i))
    [changed | placebos] = Enum.zip_with(past, & &1)
    error = table[at] |> hd() |> Enum.at(i)

    {sd, periods} =
      case PlaceStudy.pool(changed, placebos, week, at) do
        {:ok, sd, periods} -> {sd, periods}
        {:error, periods, _} -> {nil, periods}
      end

    Enum.join([panel, size, index, at, week, error, sd, periods], ",")
  end
end

lines =
  jobs
  |> Task.async_stream(judge, timeout: :infinity, max_concurrency: 6)
  |> Enum.flat_map(fn {:ok, rows} -> rows end)

File.write!(out, ["panel,places,group,day,weeks,error,sd,periods\n", Enum.map(lines, &[&1, "\n"])])

IO.puts("#{length(lines)} rows to #{out}")
