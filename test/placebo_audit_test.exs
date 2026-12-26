Code.require_file("../bench/placebo_audit/placebo_audit.ex", __DIR__)

defmodule BstsNx.PlaceboAuditTest do
  use ExUnit.Case, async: true

  @length PlaceboAudit.window_length()

  defp series(values) do
    values |> Enum.with_index() |> Map.new(fn {v, i} -> {Date.add(~D[2024-01-01], i), v} end)
  end

  test "cuts back-to-back windows and drops those with gaps or zeros" do
    whole = List.duplicate(5.0, 2 * @length + 10)
    gap = whole |> series() |> Map.delete(Date.add(~D[2024-01-01], @length + 3))

    {kept, dropped} =
      PlaceboAudit.windows(
        %{"gap" => gap, "whole" => series(whole), "zero" => series([0.0 | tl(whole)])},
        fn _ -> 0 end
      )

    assert Enum.map(kept, & &1.id) == ["gap/0", "whole/0", "whole/1", "zero/1"]
    assert Enum.map(dropped, & &1.id) == ["gap/1", "zero/0"]
    assert Enum.all?(kept, &(length(&1.values) == @length))
    assert hd(kept).intervention == Date.add(~D[2024-01-01], PlaceboAudit.pre_count())
  end

  test "staggers the dates by series name" do
    days = series(List.duplicate(5.0, 3 * @length))
    {kept, []} = PlaceboAudit.windows(%{"a" => days, "b" => days})
    starts = for %{id: id, intervention: date} <- kept, id in ["a/0", "b/0"], do: date

    assert length(kept) in 4..6
    assert length(Enum.uniq(starts)) == 2

    assert Date.diff(hd(starts), ~D[2024-01-01]) ==
             PlaceboAudit.offset("a") + PlaceboAudit.pre_count()
  end

  test "units come from the pre-period alone and express a 10% lift" do
    values = for day <- 1..@length, do: 100.0 + rem(day, 7)
    {pre, post, effect} = PlaceboAudit.standardise(values)
    changed = Enum.take(values, length(pre)) ++ Enum.map(post, fn _ -> 9000.0 end)

    assert {^pre, _, ^effect} = PlaceboAudit.standardise(changed)
    assert_in_delta Enum.sum(pre), 0.0, 1.0e-9

    lifted =
      Enum.take(values, length(pre)) ++
        (values |> Enum.drop(length(pre)) |> Enum.map(&(&1 * 1.1)))

    {_, lifted_post, _} = PlaceboAudit.standardise(lifted)
    assert_in_delta hd(lifted_post) - hd(post), effect, 1.0e-9
  end

  test "an obvious change raises the alarm and a quiet window does not" do
    {pre, _, _} = PlaceboAudit.standardise(for day <- 1..@length, do: 100.0 + rem(day * 13, 7))
    spec = PlaceboAudit.fitted_spec(:careful, pre, %{q: [1.0e-4, 1.0e-4], obs_var: 0.1})
    {pre, post} = PlaceboAudit.simulate(spec, {1, 2, 3})
    assert {length(pre), length(post)} == {90, 28}

    quiet = PlaceboAudit.analyse(spec, pre, post, 5.0, sims: 100, seed: 1)
    refute quiet.false_alarm
    assert quiet.lift_detected

    refute PlaceboAudit.analyse(spec, pre, post, 0.0, sims: 100, seed: 1).lift_detected
    shifted = Enum.map(post, &(&1 - 5.0))
    assert PlaceboAudit.analyse(spec, pre, shifted, 0.0, sims: 100, seed: 1).false_alarm
  end

  test "finds US holidays only for US series" do
    dates = fn series, start ->
      intervention = Date.add(start, PlaceboAudit.pre_count())

      %{series: series, intervention: intervention}
      |> PlaceboAudit.holidays()
      |> Enum.map(&Date.add(start, &1 - 1))
    end

    year_end = Enum.map(0..8, &Date.add(~D[2024-12-24], &1))

    assert dates.("nyc_311", ~D[2024-11-01]) ==
             [~D[2024-11-11], ~D[2024-11-28], ~D[2024-11-29]] ++
               year_end ++ [~D[2025-01-20], ~D[2025-02-17]]

    assert dates.("wikipedia_de", ~D[2024-11-01]) == year_end

    assert dates.("nyc_311", ~D[2025-05-20]) ==
             [~D[2025-05-26], ~D[2025-06-19], ~D[2025-07-04], ~D[2025-09-01]]
  end

  test "applies the stopping rules to pooled windows" do
    row = %{
      series: "a",
      false_alarm: false,
      daily_unadjusted: true,
      predicted_daily_rate: 0.2,
      final_only: false,
      final_z: 1.0,
      lift_detected: true
    }

    alarm = %{row | series: "b", false_alarm: true, final_z: 3.0}
    summary = PlaceboAudit.summarise([row, row, row, alarm])

    assert %{windows: 4, series: 2, false_alarm_rate: 0.25, median_z_rms: 2.0} = summary
    assert summary.false_alarm_interval == [0.0, 1.0]
    assert PlaceboAudit.verdict(summary) == {:fail, [:false_alarms, :understated_uncertainty]}
    assert PlaceboAudit.verdict(%{false_alarm_rate: 0.10, median_z_rms: 1.3}) == :pass
  end
end
