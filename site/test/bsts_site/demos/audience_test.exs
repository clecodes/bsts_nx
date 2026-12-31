defmodule BstsSite.Demos.AudienceTest do
  use ExUnit.Case, async: true

  alias BstsSite.Demos.Audience
  alias BstsSiteWeb.Demos.AudienceLive

  test "returns the shape the audience page consumes" do
    demo = Audience.run("Bears", "evening", 20)

    assert length(demo.recent) == Audience.chart_games()
    assert demo.lower < demo.estimate and demo.estimate < demo.upper
    assert Enum.sort(Map.keys(demo.draws)) == Enum.sort(Audience.teams())
    assert Map.keys(demo.true_draws) == Map.keys(demo.draws)
    assert demo.checked > 100
    assert demo.held.corrected > 0 and demo.held.corrected <= 1
    assert %{elapsed_ms: _, method_used: _} = demo.execution
  end

  test "the same choices give the same answer, and unknown ones are replaced" do
    drop = &Map.delete(&1, :execution)

    assert drop.(Audience.run("Owls", "evening", 20)) ==
             drop.(Audience.run("Owls", "evening", 20))

    forged = Audience.run("<script>", "midnight", "9999")
    assert forged.team == Audience.defaults().team
    assert forged.luck == Audience.luck_range().last
  end

  test "the luck of the coming game does not reach the prediction" do
    # Its audience is made after the past games and never handed to the model.
    scenario = Audience.scenario("Moles", "evening", 20)
    refute Map.has_key?(scenario.next, :value)
    assert Enum.all?(scenario.past, &(&1.time <= Audience.games()))
  end

  test "correcting brings ranges close to 8 in 10, whatever the luck" do
    for luck <- [8, 20, 30] do
      demo = Audience.run("Bears", "evening", luck)
      assert_in_delta demo.held.corrected, 0.8, 0.08
    end

    assert Audience.run("Bears", "evening", 30).held.before < 0.6
  end

  test "leaves the caller's Nx settings as they were" do
    before = {Nx.default_backend(), Nx.Defn.default_options()}
    Audience.run("Bears", "evening", 20)
    assert {Nx.default_backend(), Nx.Defn.default_options()} == before
  end

  test "words on the page follow the numbers" do
    assert AudienceLive.people(27_049) == "27,000"
    assert AudienceLive.people(940) == "900"
    demo = %{lower: 10, upper: 20, estimate: 15, simple: 12, actual: 16}
    assert AudienceLive.grade_line(demo) =~ "got it right"
    assert AudienceLive.grade_line(%{demo | actual: 21, simple: 22}) =~ "missed this time"
    assert AudienceLive.grade_line(%{demo | actual: 21, simple: 22}) =~ "simple guess was closer"
    assert AudienceLive.range_line(%{scale: 1.6}) =~ "1.6 times"
  end
end
