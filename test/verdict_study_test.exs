Code.require_file("../bench/verdict/verdict_study.ex", __DIR__)

defmodule VerdictStudyTest do
  use ExUnit.Case, async: true

  # A window whose history passes and whose interval is narrow next to 10%.
  defp row(overrides) do
    Map.merge(
      %{
        "series" => "wikipedia_xx",
        "change_date" => "2025-03-01",
        "history_reason" => nil,
        "outcome_reason" => nil,
        "scores" => [1.0, -1.0, 1.0, -1.0, 1.0, -1.0, 1.0, -1.0],
        "errors" => List.duplicate(0.0, 8),
        "year_score" => 0.0,
        "sd" => 0.01,
        "estimate" => 0.0,
        "half" => 0.015,
        "naive" => 0.0
      },
      Map.new(overrides, fn {key, value} -> {to_string(key), value} end)
    )
  end

  defp verdicts(row) do
    Map.new(VerdictStudy.arms(), fn arm ->
      {arm, VerdictStudy.judge(row, arm, 0.10, %{}).verdict}
    end)
  end

  test "each arm plants its lift on the estimate" do
    assert verdicts(row([])) == %{
             0.0 => :no_material_effect,
             0.5 => :no_material_effect,
             -0.5 => :no_material_effect,
             0.8 => :no_material_effect,
             -0.8 => :no_material_effect,
             1.0 => :cant_tell,
             -1.0 => :cant_tell,
             2.0 => :worked,
             -2.0 => :harmed
           }
  end

  test "a declined history gives no answer in any arm" do
    for overrides <- [[history_reason: "short_history"], [sd: 0.05]] do
      result = VerdictStudy.judge(row(overrides), 2.0, 0.10, %{})
      assert result.verdict == :cant_tell
      refute result.eligible
    end
  end

  test "what counts as correct and wrong" do
    assert VerdictStudy.score(0.0, :no_material_effect) == :correct
    assert VerdictStudy.score(0.8, :worked) == :wrong
    assert VerdictStudy.score(-0.8, :harmed) == :wrong
    assert VerdictStudy.score(1.0, :worked) == :correct
    assert VerdictStudy.score(1.0, :no_material_effect) == :wrong
    assert VerdictStudy.score(-2.0, :worked) == :wrong
    assert VerdictStudy.score(2.0, :cant_tell) == :declined
  end

  test "npm series are one cluster" do
    assert VerdictStudy.cluster("npm_debug") == VerdictStudy.cluster("npm_uuid")
    refute VerdictStudy.cluster("wikipedia_en") == VerdictStudy.cluster("wikipedia_vi")
  end

  test "too few eligible windows is inconclusive, not a pass" do
    rows = for i <- 1..20, do: row(series: "wikipedia_#{i}")
    assert {:inconclusive, _} = VerdictStudy.verdict(rows, %{}, 200)
  end

  test "a quiet correct method passes and one that misses its effects does not" do
    rows = for i <- 1..20, j <- 1..10, do: row(series: "wikipedia_#{i}", naive: noise(i * j))
    assert {:pass, rules} = VerdictStudy.verdict(rows, %{}, 200)
    assert Enum.all?(rules, & &1.holds)

    biased = Enum.map(rows, &Map.put(&1, "estimate", 0.15))
    assert {:fail, rules} = VerdictStudy.verdict(biased, %{}, 200)
    refute Enum.find(rules, &(&1.rule == :coverage)).holds
  end

  defp noise(i), do: 0.04 * :math.sin(i)

  test "windows start a year after the data does, then every 28 days" do
    values = Map.new(0..599, &{Date.add(~D[2023-01-01], &1), 1.0})
    [first, second | _] = windows = VerdictStudy.change_dates("name", values)

    assert Date.diff(first, ~D[2023-01-01]) in 454..481
    assert Date.diff(second, first) == 28
    assert Date.compare(Date.add(List.last(windows), 27), ~D[2024-08-22]) != :gt
  end
end
