# Writes a CSV of synthetic daily series with no change in them, in the format
# of series.csv, to try run.exs and report.exs before real data.
#
#     mix run bench/verdict/simulate.exs OUT.csv
#
# Each series is a log random walk with a weekly pattern and noise. Noise and
# drift differ between series, so that some pass the gate at 10% and some not.
[out] = System.argv()

rows =
  for index <- 1..12 do
    noise = Enum.at([0.02, 0.04, 0.08, 0.16], rem(index, 4))
    drift = Enum.at([0.001, 0.004, 0.012], rem(index, 3))

    {values, _} =
      Enum.map_reduce(0..1095, {0.0, :rand.seed_s(:exsss, index)}, fn i, {level, rand} ->
        {step, rand} = :rand.normal_s(rand)
        {error, rand} = :rand.normal_s(rand)
        level = level + drift * step
        weekly = 0.15 * :math.sin(2 * :math.pi() * i / 7)
        value = 1.0e5 * :math.exp(level + weekly + noise * error)
        {[Date.to_iso8601(Date.add(~D[2023-01-01], i)), ?,, "#{round(value)}"], {level, rand}}
      end)

    Enum.map(values, &["simulated_#{index},", &1, ?\n])
  end

File.write!(out, ["series,date,value\n", rows])
