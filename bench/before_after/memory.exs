# Bytes of posterior states held with the full history kept (as every call did
# before) and with only the last time step kept. Needs the merged code.
#
#     mix run bench/before_after/memory.exs
alias BstsNx.{Components, GibbsSampler}

Logger.configure(level: :error)

spec =
  Components.compose_specs(
    Components.local_linear_trend_spec(initial_level: 100.0),
    Components.seasonal_spec(7)
  )

obs = for i <- 1..144, do: 100.0 + :math.sin(i)

for {label, opts} <- [all: [], terminal: [retain: :terminal]] do
  bytes =
    obs
    |> GibbsSampler.sample_structured(spec, 20, [seed: 1] ++ opts)
    |> Enum.flat_map(&(&1.states ++ &1.state_covs))
    |> Enum.sum_by(&Nx.byte_size/1)

  IO.puts("MEMORY #{label} #{bytes}")
end
