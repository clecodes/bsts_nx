# Compares daily monitoring with and without its guards against unusual days.
# Runs one shard and prints one JSON object per window and arm. Use run.sh for
# the whole thing; CONFIRMATION.md explains the design.
#
#     bash bench/placebo_audit/run.sh confirm
#
#   PA_SHARD   which windows to take, as index/count (default 0/1)
#   PA_DATA    confirm.csv (default) or series.csv, the data the fix was built on
#   PA_LIMIT   stop after this many windows in the shard, for a trial run
Code.require_file("placebo_audit.ex", __DIR__)
Logger.configure(level: :error)

[shard, shards] =
  System.get_env("PA_SHARD", "0/1") |> String.split("/") |> Enum.map(&String.to_integer/1)

{windows, dropped} =
  Path.join(__DIR__, System.get_env("PA_DATA", "confirm.csv"))
  |> PlaceboAudit.load()
  |> PlaceboAudit.windows()

if shard == 0, do: IO.puts(:stderr, "#{length(windows)} windows, #{length(dropped)} dropped")

on_exla = fn ->
  Nx.global_default_backend(EXLA.Backend)
  Nx.Defn.global_default_options(compiler: EXLA)
end

on_default = fn ->
  Nx.global_default_backend(Nx.BinaryBackend)
  Nx.Defn.global_default_options(compiler: Nx.Defn.Evaluator)
end

fit_all = fn jobs ->
  on_exla.()

  fitted =
    jobs
    |> Task.async_stream(
      &Map.put(&1, :fit, PlaceboAudit.fit(:careful, &1.pre, &1.index, &1.ignore)),
      max_concurrency: 2,
      timeout: :infinity
    )
    |> Enum.map(fn {:ok, job} -> job end)

  on_default.()
  fitted
end

real =
  windows
  |> Enum.with_index()
  |> Enum.filter(fn {_, index} -> rem(index, shards) == shard end)
  |> Enum.take(System.get_env("PA_LIMIT", "1000000") |> String.to_integer())
  |> Enum.map(fn {window, index} ->
    {pre, post, effect} = PlaceboAudit.standardise(window.values)
    %{window: window, index: index, pre: pre, post: post, effect: effect, ignore: []}
  end)

plain = fit_all.(real)
holidays = fit_all.(Enum.map(real, &%{&1 | ignore: PlaceboAudit.holidays(&1.window)}))

simulated =
  plain
  |> Enum.map(fn job ->
    spec = PlaceboAudit.fitted_spec(:careful, job.pre, job.fit)
    {pre, post} = PlaceboAudit.simulate(spec, {job.index + 1, 7, 7})
    %{job | pre: pre, post: post}
  end)
  |> fit_all.()

IO.puts(:stderr, "shard #{shard}: fitted")

# Same fits and same simulation seeds for the first two, so they are paired.
arms = [
  {"unguarded", "real", plain, [day_limit: nil]},
  {"guarded", "real", plain, []},
  {"guarded_holidays", "real", holidays, []},
  {"guarded", "simulated", simulated, []}
]

for {arm, world, jobs, options} <- arms, job <- jobs do
  result =
    :careful
    |> PlaceboAudit.fitted_spec(job.pre, job.fit)
    |> PlaceboAudit.analyse(
      job.pre,
      job.post,
      job.effect,
      [seed: job.index, ignore: job.ignore] ++ options
    )

  %{
    id: job.window.id,
    series: job.window.series,
    intervention: Date.to_iso8601(job.window.intervention),
    arm: arm,
    world: world,
    ignored: length(job.ignore)
  }
  |> Map.merge(result)
  |> JSON.encode!()
  |> IO.puts()
end

IO.puts(:stderr, "shard #{shard}: done")
