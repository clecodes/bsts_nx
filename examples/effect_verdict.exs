# Did a change work? One answer from a daily series, a change date and the
# smallest effect that matters. Synthetic data.
#
#     mix run examples/effect_verdict.exs
#
# Fits the model ten times per series, so it takes a minute or more on the
# default backend. It uses EXLA when EXLA is built.
alias BstsNx.EffectVerdict

Logger.configure(level: :warning)

if Code.ensure_loaded?(EXLA.Backend) do
  Nx.global_default_backend(EXLA.Backend)
  Nx.Defn.global_default_options(compiler: EXLA)
end

change_date = ~D[2025-06-02]

# Sign-ups a day: a weekly pattern and day-to-day noise, from 500 days before the
# change to the last of the 28 days judged.
series = fn noise ->
  {pairs, _} =
    Enum.map_reduce(-500..27, :rand.seed_s(:exsss, 7), fn offset, rand ->
      {z, rand} = :rand.normal_s(rand)
      day = Date.add(change_date, offset)
      weekly = 0.15 * :math.sin(2 * :math.pi() * Date.day_of_week(day) / 7)
      {{day, 2000 * :math.exp(weekly + noise * z)}, rand}
    end)

  Map.new(pairs)
end

lift = fn values, factor ->
  Map.new(values, fn {day, value} ->
    {day, if(Date.compare(day, change_date) == :lt, do: value, else: value * factor)}
  end)
end

percent = fn fraction -> "#{Float.round(100 * fraction, 1)}%" end

report = fn label, result ->
  IO.puts("\n#{label}: #{result.verdict}#{result.reason && " (#{result.reason})"}")

  if effect = result.effect do
    IO.puts(
      "  effect #{percent.(effect.estimate)}, " <>
        "range #{percent.(effect.lower)} to #{percent.(effect.upper)}"
    )
  end

  if result.settle, do: IO.puts("  #{result.settle}")
end

# Before the change: can this history answer the question at all?
quiet = series.(0.03)
plan = EffectVerdict.check(quiet, change_date: change_date, smallest_effect: 0.10)

IO.puts(
  "History check: #{plan.reason || "passed"}; smallest change it could reliably detect " <>
    percent.(plan.detectable)
)

# 28 days later. Four possible worlds, each judged against the same frozen plan.
for {label, factor} <- [
      {"No change", 1.0},
      {"A 25% lift", 1.25},
      {"A 10% lift, right at the line", 1.10},
      {"A 25% drop", 0.75}
    ] do
  report.(label, EffectVerdict.evaluate(plan, lift.(quiet, factor)))
end

# A series too noisy for the question is turned down before any outcome is read.
noisy = series.(0.4)
plan = EffectVerdict.check(noisy, change_date: change_date, smallest_effect: 0.10)
report.("Noisy series", EffectVerdict.evaluate(plan, noisy))
