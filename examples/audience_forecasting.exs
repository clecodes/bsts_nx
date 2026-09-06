# Run from the repository root:
#   mix run examples/audience_forecasting.exs
#   mix run examples/audience_forecasting.exs --samples 400 --burn-in 400
Code.require_file("support/audience_workflow.exs", __DIR__)

# A portable, reproducible CPU example. Configure accelerated execution in
# your application separately if desired.
Nx.default_backend(Nx.BinaryBackend)

{options, arguments, invalid} =
  OptionParser.parse(System.argv(), strict: [samples: :integer, burn_in: :integer])

samples = Keyword.get(options, :samples, 120)
burn_in = Keyword.get(options, :burn_in, 120)

unless arguments == [] and invalid == [] and samples > 0 and burn_in >= 0 do
  raise ArgumentError,
        "usage: mix run examples/audience_forecasting.exs [--samples N] [--burn-in N]"
end

IO.puts(
  "Synthetic audience forecast: 56 training days, 14 held-out days; #{samples} draws per model."
)

IO.puts("Fitting PUT and share on the logit scale with three calendar/event inputs...")
result = Examples.AudienceWorkflow.run(num_samples: samples, burn_in: burn_in)

summary = BstsNx.Forecast.summary(result.audience)
IO.puts("\nMeasured audience proxy per spot (persons; 90% predictive interval):")
IO.puts("date         spots      mean       lower       upper")

Enum.zip([result.holdout, summary.mean, summary.lower, summary.upper])
|> Enum.each(fn {row, mean, lower, upper} ->
  IO.puts(
    "#{row.date}   #{row.spots}          #{round(mean)}      #{round(lower)}       #{round(upper)}"
  )
end)

IO.inspect(
  Map.take(result.risk, [
    :guarantee,
    :expected_delivery,
    :conservative_delivery,
    :underdelivery_probability,
    :expected_shortfall,
    :conditional_expected_shortfall
  ]),
  label: "\nFlight risk (gross impressions; measured audience proxy)"
)

IO.inspect(result.makegood_units, label: "Expected makegood units at 100,000 impressions/unit")

IO.inspect(result.holdout_metrics,
  label: "Held-out measurement scores (14 days, descriptive only)"
)

IO.puts("\nSeparate fits assume conditional independence. Paths include observation noise.")

IO.puts(
  "This fixture demonstrates execution; it does not establish convergence or calibrated tail risk."
)
