# Runs one shard of the placebo audit and prints one JSON object per window.
# Use run.sh for the whole audit; README.md explains the design.
#
#     MIX_ENV=test PA_SHARD=0/3 mix run bench/placebo_audit/audit.exs > shard0.jsonl
#
#   PA_SHARD   which windows to take, as index/count (default 0/1)
#   PA_ARMS    comma-separated model:world pairs (default: the full design)
#   PA_LIMIT   stop after this many windows in the shard, for a trial run
#
# Fitting runs on EXLA and the peeking simulation on the default backend: each
# is several times faster there.
Code.require_file("placebo_audit.ex", __DIR__)
Logger.configure(level: :error)

[shard, shards] =
  System.get_env("PA_SHARD", "0/1") |> String.split("/") |> Enum.map(&String.to_integer/1)

arms =
  System.get_env("PA_ARMS", "careful:real,careful:simulated,defaults:real")
  |> String.split(",")
  |> Enum.map(fn arm ->
    [model, world] = String.split(arm, ":")
    {String.to_atom(model), String.to_atom(world)}
  end)

{windows, dropped} =
  Path.join(__DIR__, "series.csv") |> PlaceboAudit.load() |> PlaceboAudit.windows()

if shard == 0, do: IO.puts(:stderr, "#{length(windows)} windows, #{length(dropped)} dropped")

limit = System.get_env("PA_LIMIT", "1000000") |> String.to_integer()

windows =
  windows
  |> Enum.with_index()
  |> Enum.filter(fn {_, index} -> rem(index, shards) == shard end)
  |> Enum.take(limit)

on_exla = fn ->
  Nx.global_default_backend(EXLA.Backend)
  Nx.Defn.global_default_options(compiler: EXLA)
end

on_default = fn ->
  Nx.global_default_backend(Nx.BinaryBackend)
  Nx.Defn.global_default_options(compiler: Nx.Defn.Evaluator)
end

each = fn items, fun ->
  items
  |> Task.async_stream(fun, max_concurrency: 2, timeout: :infinity)
  |> Enum.map(fn {:ok, result} -> result end)
end

started = System.monotonic_time(:millisecond)

note = fn text ->
  seconds = div(System.monotonic_time(:millisecond) - started, 1000)
  IO.puts(:stderr, "shard #{shard}: #{text} at #{seconds}s")
end

# Every arm needs a fit to the real pre-period: the simulated world is drawn
# from it.
on_exla.()

jobs =
  each.(
    for({window, index} <- windows, {model, _} = arm <- arms, do: {window, index, model, arm}),
    fn
      {window, index, model, {_, world}} ->
        {pre, post, effect} = PlaceboAudit.standardise(window.values)
        fit = PlaceboAudit.fit(model, pre, index)

        %{
          window: window,
          index: index,
          model: model,
          world: world,
          pre: pre,
          post: post,
          effect: effect,
          fit: fit
        }
    end
  )

note.("fitted")
on_default.()

jobs =
  Enum.map(jobs, fn
    %{world: :real} = job ->
      job

    job ->
      {pre, post} =
        job.model
        |> PlaceboAudit.fitted_spec(job.pre, job.fit)
        |> PlaceboAudit.simulate({job.index + 1, 7, 7})

      %{job | pre: pre, post: post, fit: nil}
  end)

on_exla.()

jobs =
  each.(jobs, fn
    %{fit: nil} = job -> %{job | fit: PlaceboAudit.fit(job.model, job.pre, job.index)}
    job -> job
  end)

note.("refitted simulated windows")
on_default.()

Enum.each(jobs, fn job ->
  result =
    job.model
    |> PlaceboAudit.fitted_spec(job.pre, job.fit)
    |> PlaceboAudit.analyse(job.pre, job.post, job.effect, seed: job.index, day_limit: nil)

  %{
    id: job.window.id,
    series: job.window.series,
    intervention: Date.to_iso8601(job.window.intervention),
    model: job.model,
    world: job.world,
    q: job.fit.q,
    obs_var: job.fit.obs_var
  }
  |> Map.merge(result)
  |> JSON.encode!()
  |> IO.puts()
end)

note.("done")
