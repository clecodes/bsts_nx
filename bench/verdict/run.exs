# Measures every window of a CSV of daily series and writes one JSON object per
# window. report.exs scores them. README.md explains the design.
#
#     MIX_ENV=test mix run bench/verdict/run.exs DATA.csv OUT.jsonl
#
#   VD_SERIES   only these series, comma separated
#   VD_LIMIT    at most this many windows per series, for a trial run
#   VD_SAMPLES  posterior samples per fit (default 200)
#   VD_TRAIN    training days (default 90; windows still start at day 454 or later)
#   VD_SEED     added to every fit seed, to see how often verdicts change
#
# OUT is appended to one series at a time, and series already in it are
# skipped, so an interrupted run can be resumed. Uses EXLA when it is built.
Code.require_file("verdict_study.ex", __DIR__)
Logger.configure(level: :error)

[data, out] = System.argv()

if Code.ensure_loaded?(EXLA.Backend) do
  Nx.global_default_backend(EXLA.Backend)
  Nx.Defn.global_default_options(compiler: EXLA)
end

integer = fn name, default -> name |> System.get_env(default) |> String.to_integer() end
offset = integer.("VD_SEED", "0")
limit = integer.("VD_LIMIT", "1000000")
train = integer.("VD_TRAIN", "90")

# Each origin is fitted once: a later window's backtest is an earlier window's
# analysis.
cache = :ets.new(:fits, [:public, :set])

calibrate = fn values, spec, opts ->
  opts = Keyword.update!(opts, :seed, &(&1 + offset))
  key = {values, opts}

  case :ets.lookup(cache, key) do
    [{_, fitted}] ->
      fitted

    [] ->
      fitted = BstsNx.ExperimentPlanner.calibrate(values, spec, opts)
      :ets.insert(cache, {key, fitted})
      fitted
  end
end

settings = %{calibrate: calibrate, num_samples: integer.("VD_SAMPLES", "200"), train: train}

done =
  if File.exists?(out),
    do: out |> File.stream!() |> MapSet.new(&JSON.decode!(&1)["series"]),
    else: MapSet.new()

wanted = System.get_env("VD_SERIES", "") |> String.split(",", trim: true)

series =
  data
  |> PlaceboAudit.load()
  |> Enum.filter(fn {name, _} -> wanted == [] or name in wanted end)
  |> Enum.reject(fn {name, _} -> name in done end)
  |> Enum.sort()

started = System.monotonic_time(:second)

series
|> Task.async_stream(
  fn {name, values} ->
    rows =
      name
      |> VerdictStudy.change_dates(values)
      |> Enum.take(limit)
      |> Enum.map(&VerdictStudy.measure(name, values, &1, settings))

    {name, rows}
  end,
  max_concurrency: 2,
  timeout: :infinity
)
|> Enum.each(fn {:ok, {name, rows}} ->
  File.write!(out, Enum.map(rows, &[JSON.encode!(&1), ?\n]), [:append])

  IO.puts(
    :stderr,
    "#{name}: #{length(rows)} windows at #{System.monotonic_time(:second) - started}s"
  )
end)
