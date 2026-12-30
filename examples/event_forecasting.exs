# Run from the repository root:
#
#     mix run examples/event_forecasting.exs
#
# Six concert halls each host visiting performers. How many people will come to one
# hall's next concert, given who is playing and whether it is in the evening? The
# attendance is synthetic, so the learned draw of each performer can be compared
# with the planted one, and the ranges can be checked on concerts held back.

alias BstsNx.EventForecast

draws = %{"Ash" => 0.6, "Birch" => 0.3, "Cedar" => 0.0, "Dogwood" => -0.3, "Elm" => -0.6}
performers = Map.keys(draws)
evening_effect = 0.4
noise_sd = 0.2

# 40 concerts in each hall, in logs so that effects are percentages.
{concerts, _rand} =
  Enum.flat_map_reduce(1..6, :rand.seed_s(:exsss, 2026), fn hall, rand ->
    Enum.map_reduce(1..40, rand, fn number, rand ->
      {pick, rand} = :rand.uniform_s(length(performers), rand)
      {coin, rand} = :rand.uniform_s(rand)
      {noise, rand} = :rand.normal_s(rand)
      performer = Enum.at(performers, pick - 1)
      evening = coin < 0.6

      value =
        6.0 + 0.3 * hall + draws[performer] + if(evening, do: evening_effect, else: 0.0) +
          noise_sd * noise

      {%{
         series: hall,
         number: number,
         value: value,
         features: %{evening: evening},
         labels: [performer]
       }, rand}
    end)
  end)

# Learn from the first 30 concerts of each hall only. The evening effect is removed
# first, so a performer who mostly plays evenings does not get the credit for it.
{past, held_back} = Enum.split_with(concerts, &(&1.number <= 30))

adjusted =
  for c <- past,
      do: %{c | value: c.value - if(c.features.evening, do: evening_effect, else: 0.0)}

learned = EventForecast.learn_label_effects(adjusted, shrinkage: 5)

IO.puts("Performer   planted   learned   concerts")

for name <- performers do
  IO.puts(
    String.pad_trailing(name, 10) <>
      String.pad_leading(:erlang.float_to_binary(draws[name], decimals: 2), 9) <>
      String.pad_leading(:erlang.float_to_binary(learned.effects[name], decimals: 2), 10) <>
      String.pad_leading("#{learned.counts[name]}", 11)
  )
end

settings = [
  obs_var: noise_sd * noise_sd,
  process_var: 0.0001,
  feature_effects: %{evening: evening_effect},
  label_effects: learned.effects,
  alpha: 0.2
]

# One request: hall 3's next concert, an evening with Ash.
history = Enum.filter(past, &(&1.series == 3))
next = %{features: %{evening: true}, labels: ["Ash"]}
{microseconds, result} = :timer.tc(fn -> EventForecast.forecast(history, next, settings) end)

IO.puts("""

Hall 3, evening, Ash: about #{round(:math.exp(result.mean))} people
80% range: #{round(:math.exp(result.lower))} to #{round(:math.exp(result.upper))}
Worked out from #{result.history_count} past concerts in #{Float.round(microseconds / 1000, 1)} ms
""")

# Do the ranges hold? Forecast each held-back concert from the ones before it.
inside =
  for c <- held_back do
    history = Enum.filter(concerts, &(&1.series == c.series and &1.number < c.number))
    r = EventForecast.forecast(history, Map.take(c, [:features, :labels]), settings)
    r.lower <= c.value and c.value <= r.upper
  end

IO.puts("80% ranges held #{Enum.count(inside, & &1)} of #{length(inside)} held-back concerts")
