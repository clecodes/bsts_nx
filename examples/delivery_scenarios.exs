# Run from the repository root: mix run examples/delivery_scenarios.exs
#
# Synthetic, equally weighted scenarios make the effect of dependence visible
# without fitting a model. Each row describes one complete two-period future:
# either low viewing/share followed by high viewing/share, or the reverse.
# The shared row labels supply dependence; this example does not learn a joint
# model or claim that these two scenarios are calibrated posterior samples.

alias BstsNx.Applications.AudienceForecast
alias BstsNx.Applications.MakegoodRisk
alias BstsNx.Forecast

alpha = 0.20
viewing_paths = [[0.30, 0.60], [0.60, 0.30]]
share_paths = [[0.10, 0.25], [0.25, 0.10]]

# All quantities use the same population and time periods. PUT and share are
# fractions, not percentages. The universe is persons; exposure counts are
# scheduled spots, so the weighted total is gross person-impressions, not reach.
universe = [1_000_000.0, 1_100_000.0]
exposures = [1.0, 1.0]
guarantee = 190_000.0

viewing = Forecast.new(viewing_paths, alpha: alpha)
share = Forecast.new(share_paths, alpha: alpha)

aligned_audience =
  AudienceForecast.combine(viewing, share, universe,
    metadata: %{dependence: :supplied_common_scenarios}
  )

aligned_risk = MakegoodRisk.evaluate(aligned_audience, exposures, guarantee)

# Deliberately change the assumption: the Cartesian product gives all four
# viewing/share path combinations equal weight. Each component's marginal
# forecast and complete temporal paths stay intact, but their shared scenario
# dependence is lost. This is the wrong assumption for the common scenarios
# above; it is not a method for inferring dependence from matching draw shapes.
independent_pairs = for viewing <- viewing_paths, share <- share_paths, do: {viewing, share}
{independent_viewing_paths, independent_share_paths} = Enum.unzip(independent_pairs)

independent_audience =
  AudienceForecast.combine(
    Forecast.new(independent_viewing_paths, alpha: alpha),
    Forecast.new(independent_share_paths, alpha: alpha),
    universe,
    metadata: %{dependence: :assumed_independent_components}
  )

independent_risk = MakegoodRisk.evaluate(independent_audience, exposures, guarantee)

number = fn value -> :erlang.float_to_binary(value * 1.0, decimals: 0) end
percent = fn value -> :erlang.float_to_binary(100.0 * value, decimals: 1) <> "%" end

IO.puts("Synthetic delivery scenarios: supplied dependence, no model fitting")
IO.puts("Guarantee: #{number.(guarantee)} gross person-impressions")

for {label, risk} <- [
      {"Aligned common scenarios (2 equally weighted paths)", aligned_risk},
      {"Independence benchmark (4 equally weighted path pairs)", independent_risk}
    ] do
  totals = risk.delivery_forecast |> Forecast.draws_to_lists() |> List.flatten()

  IO.puts("""

  #{label}
    Delivery draws: #{Enum.map_join(totals, ", ", number)}
    Expected delivery: #{number.(risk.expected_delivery)}
    Empirical interval (alpha=#{alpha}): #{number.(risk.lower_delivery)} to #{number.(risk.upper_delivery)}
    Probability below guarantee: #{percent.(risk.underdelivery_probability)}
    Expected shortfall across all paths: #{number.(risk.expected_shortfall)}
    Expected shortfall when below guarantee: #{number.(risk.conditional_expected_shortfall)}
  """)
end

# Quantiles do not commute with addition. These marginal lower bounds come
# from different scenario rows, so their sum is not a possible flight total.
# Aggregate each complete path first, then summarize those totals.
marginal_summary = Forecast.summary(aligned_audience)

sum_marginal_lower =
  marginal_summary.lower
  |> Enum.zip(exposures)
  |> Enum.reduce(0.0, fn {lower, exposure}, total -> total + lower * exposure end)

IO.puts("""
Summing marginal lower bounds: #{number.(sum_marginal_lower)}
Lower bound after aggregating aligned paths: #{number.(aligned_risk.lower_delivery)}

The two calculations use the same marginal inputs but different operations.
Keep complete trajectories for flight totals and state the dependence assumption.
With only two or four scenarios, probabilities and quantiles are deliberately coarse.
""")
