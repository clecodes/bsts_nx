defmodule BstsSite.Demos.GibbsTest do
  use ExUnit.Case, async: true

  alias BstsSite.Demos.Gibbs

  test "sample preserves replay traces and equal-tailed summary projections" do
    run = Gibbs.scenario().observations |> Gibbs.sample()
    draws = List.flatten(run.obs_var_traces)
    {lower, upper} = BstsNx.Utils.percentile_interval(Enum.sort(draws), length(draws), 0.05)

    assert Enum.map(run.obs_var_traces, &length/1) == [70, 70, 70]
    assert Enum.map(run.process_var_traces, &length/1) == [70, 70, 70]
    assert run.obs_var_summary.n == 210
    assert run.obs_var_summary.mean == Enum.sum(draws) / length(draws)
    assert run.obs_var_summary.lower == lower
    assert run.obs_var_summary.upper == upper
  end
end
