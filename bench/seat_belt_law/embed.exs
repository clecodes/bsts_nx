# Puts the output of run.sh into the demo page.
#
#     elixir bench/seat_belt_law/embed.exs results.jsonl page.html
[results, page] = System.argv()

runs = results |> File.stream!() |> Enum.map(&JSON.decode!/1)

drivers =
  Path.join(__DIR__, "casualties.csv")
  |> File.stream!()
  |> Stream.drop(1)
  |> Enum.map(&(&1 |> String.split(",") |> Enum.at(1) |> String.to_integer()))

data = JSON.encode!(%{drivers: drivers, runs: runs})
html = File.read!(page)
[before, rest] = String.split(html, "/*DATA*/", parts: 2)
[_old, rest] = String.split(rest, "/*END*/", parts: 2)
File.write!(page, [before, "/*DATA*/", data, "/*END*/", rest])
