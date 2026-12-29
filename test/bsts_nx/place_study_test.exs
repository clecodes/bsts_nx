defmodule BstsNx.PlaceStudyTest do
  use ExUnit.Case, async: true

  alias BstsNx.PlaceStudy

  @first ~D[2024-01-01]
  @change Date.add(@first, 560)
  @changed ["p1", "p2"]

  # Ten places sharing a yearly wave, a weekday pattern and a common shock, each
  # with its own size and noise.
  setup_all do
    {shared, rand} = normals(:rand.seed_s(:exsss, 11), 616)

    {places, _} =
      Enum.map_reduce(1..10, rand, fn i, rand ->
        {own, rand} = normals(rand, 616)

        values =
          [shared, own]
          |> Enum.zip()
          |> Enum.with_index(fn {common, noise}, day ->
            wave = 0.2 * :math.sin(2 * :math.pi() * day / 365)
            weekday = 0.1 * rem(day, 7)
            log = 4 + i / 5 + wave + weekday + 0.1 * common + 0.08 * noise
            {Date.add(@first, day), :math.exp(log)}
          end)

        {{"p#{i}", Map.new(values)}, rand}
      end)

    %{places: Map.new(places)}
  end

  defp normals(rand, count),
    do: Enum.map_reduce(1..count, rand, fn _, r -> :rand.normal_s(r) end)

  defp update(places, names, fun) do
    Map.new(places, fn {name, values} ->
      if name in names,
        do: {name, Map.new(values, fn {day, v} -> {day, fun.(day, v)} end)},
        else: {name, values}
    end)
  end

  defp from_change(places, names, factor) do
    update(places, names, fn day, v ->
      if Date.compare(day, @change) == :lt, do: v, else: v * factor
    end)
  end

  describe "estimate/2" do
    @opts [changed: @changed, change_date: @change, weeks: 4]

    test "recovers a planted effect", %{places: places} do
      none = PlaceStudy.estimate(places, @opts)
      rise = PlaceStudy.estimate(from_change(places, @changed, 1.2), @opts)

      assert none.lower < 0 and none.upper > 0
      assert_in_delta 1 + rise.effect, 1.2 * (1 + none.effect), 1.0e-9
      assert rise.lower > 0 and rise.lower < rise.effect and rise.effect < rise.upper
      assert_in_delta rise.effect, 0.2, 0.04
      assert rise.reason == nil
    end

    test "the width of the range comes only from before the change", %{places: places} do
      none = PlaceStudy.estimate(places, @opts)
      fall = PlaceStudy.estimate(from_change(places, @changed, 0.5), @opts)

      assert fall.upper < 0
      assert fall.detectable_rise == none.detectable_rise

      assert_in_delta (1 + fall.upper) / (1 + fall.lower),
                      (1 + none.upper) / (1 + none.lower),
                      1.0e-9
    end

    test "a change everywhere is not an effect", %{places: places} do
      none = PlaceStudy.estimate(places, @opts)
      all = PlaceStudy.estimate(from_change(places, Map.keys(places), 2.0), @opts)
      assert_in_delta all.effect, none.effect, 1.0e-9
    end

    test "does not depend on units", %{places: places} do
      scaled = update(places, ["p1", "p5"], fn _, v -> v * 1000 end)
      a = PlaceStudy.estimate(places, @opts)
      b = PlaceStudy.estimate(scaled, @opts)
      for key <- [:effect, :lower, :upper], do: assert_in_delta(a[key], b[key], 1.0e-9)
    end

    test "a few gaps, zeros and nils matter little", %{places: places} do
      holes = fn hole ->
        update(places, ["p1", "p4"], fn day, v ->
          if rem(Date.diff(day, @first), 37) == 5, do: hole, else: v
        end)
      end

      full = PlaceStudy.estimate(places, @opts)
      nils = PlaceStudy.estimate(holes.(nil), @opts)
      assert_in_delta nils.effect, full.effect, 0.03
      assert PlaceStudy.estimate(holes.(0), @opts) == nils
    end

    test "says why there is no answer", %{places: places} do
      late = PlaceStudy.estimate(places, Keyword.put(@opts, :weeks, 9))
      assert late.effect == nil
      assert late.reason =~ "must reach"

      early = PlaceStudy.estimate(places, Keyword.put(@opts, :change_date, Date.add(@first, 400)))
      assert early.reason == "55 more days of history are needed."

      closed = from_change(places, ["p1"], 0)
      assert PlaceStudy.estimate(closed, @opts).reason =~ "Too many days are missing"
    end
  end

  describe "a weekday that is only sometimes reported" do
    # Sundays are twice as busy at p1 and p2, and nothing ever changes.
    setup do
      day_values = fn factor ->
        Map.new(0..615, fn i ->
          day = Date.add(@first, i)
          {day, 100 * if(Date.day_of_week(day) == 7, do: factor, else: 1) * (1 + rem(i, 5) / 50)}
        end)
      end

      %{flat: Map.new(1..6, &{"p#{&1}", day_values.(if &1 <= 2, do: 2, else: 1)})}
    end

    defp drop_sundays(values, from, to) do
      Map.reject(values, fn {day, _} ->
        i = Date.diff(day, @first)
        Date.day_of_week(day) == 7 and i >= from and i <= to
      end)
    end

    test "gives no estimate when it was missing before the change", %{flat: flat} do
      places = Map.update!(flat, "p1", &drop_sundays(&1, 469, 559))
      result = PlaceStudy.estimate(places, changed: ["p1"], change_date: @change, weeks: 4)
      assert result.effect == nil
      assert result.reason =~ "missing"
    end

    test "is no effect when a comparison place stops reporting it", %{flat: flat} do
      places = Map.update!(flat, "p2", &drop_sundays(&1, 560, 615))
      result = PlaceStudy.estimate(places, changed: ["p1"], change_date: @change, weeks: 4)
      assert_in_delta result.effect, 0.0, 0.005
    end
  end

  describe "regular closing days" do
    @opts [changed: @changed, change_date: @change, weeks: 4]

    defp close(places, names, weekdays, except \\ []) do
      update(places, names, fn day, v ->
        if Date.day_of_week(day) in weekdays and day not in except, do: nil, else: v
      end)
    end

    test "one or two a week still give a plan and an estimate", %{places: places} do
      for weekdays <- [[7], [1], [6, 7]] do
        closed = close(places, Map.keys(places), weekdays)
        plan = PlaceStudy.plan(closed, changed: @changed, change_date: @change)
        assert Enum.all?(plan, &(&1.reason == nil and &1.detectable_rise > 0))

        none = PlaceStudy.estimate(closed, @opts)
        lifted = close(from_change(places, @changed, 1.2), Map.keys(places), weekdays)
        rise = PlaceStudy.estimate(lifted, @opts)
        assert_in_delta 1 + rise.effect, 1.2 * (1 + none.effect), 1.0e-9
        assert_in_delta rise.effect, 0.2, 0.04
        assert rise.detectable_rise == Enum.at(plan, 1).detectable_rise
      end
    end

    test "are the same whether given as zero, nil or no row", %{places: places} do
      nils = close(places, Map.keys(places), [7])
      zeros = update(nils, Map.keys(places), fn _, v -> v || 0 end)

      absent =
        Map.new(nils, fn {name, values} -> {name, Map.filter(values, fn {_, v} -> v end)} end)

      assert %{reason: nil} = expected = PlaceStudy.estimate(nils, @opts)
      assert PlaceStudy.estimate(zeros, @opts) == expected
      assert PlaceStudy.estimate(absent, @opts) == expected
    end

    test "may differ between places", %{places: places} do
      # The changed places close on Sundays and the others do not.
      only_changed = PlaceStudy.estimate(close(places, @changed, [7]), @opts)
      all = PlaceStudy.estimate(close(places, Map.keys(places), [7]), @opts)
      assert only_changed.effect == all.effect

      # A comparison place closed on a day the changed places open is left out.
      one_closed = PlaceStudy.estimate(close(places, ["p9"], [7]), @opts)
      assert one_closed.effect == PlaceStudy.estimate(Map.delete(places, "p9"), @opts).effect

      others = Map.keys(places) -- @changed
      assert PlaceStudy.estimate(close(places, others, [7]), @opts).reason =~ "same weekdays"
    end

    test "are left out even when the place opens on a few of them", %{places: places} do
      sundays = for i <- 0..3, do: Date.add(~D[2024-12-01], 7 * i)
      assert Enum.all?(sundays, &(Date.day_of_week(&1) == 7))
      names = Map.keys(places)

      assert PlaceStudy.estimate(close(places, names, [7], sundays), @opts) ==
               PlaceStudy.estimate(close(places, names, [7]), @opts)
    end

    test "are judged from before the change only", %{places: places} do
      closed = close(places, Map.keys(places), [7])

      opened =
        Map.new(closed, fn {name, values} ->
          {name,
           Map.new(values, fn {day, v} ->
             {day, if(Date.compare(day, @change) == :lt, do: v, else: places[name][day])}
           end)}
        end)

      assert PlaceStudy.estimate(opened, @opts) == PlaceStudy.estimate(closed, @opts)
    end

    test "at the end of the study need not be in the data", %{places: places} do
      closed = close(places, Map.keys(places), [6, 7])
      # Starting on a Monday, the fourth week ends on day 27 and its Friday is day 25.
      assert Date.day_of_week(@change) == 1

      until = fn days ->
        last = Date.add(@change, days)

        Map.new(closed, fn {name, values} ->
          {name, Map.reject(values, fn {day, _} -> Date.after?(day, last) end)}
        end)
      end

      assert %{reason: nil} = full = PlaceStudy.estimate(until.(27), @opts)
      assert PlaceStudy.estimate(until.(25), @opts) == full
      assert PlaceStudy.estimate(until.(24), @opts).reason =~ "must reach"
    end

    test "need five open weekdays", %{places: places} do
      closed = close(places, Map.keys(places), [5, 6, 7])
      assert PlaceStudy.estimate(closed, @opts).reason =~ "Too few usable past periods"
    end

    test "do not stop a place with a long outage from being refused", %{places: places} do
      closed = update(places, @changed, fn _, _ -> nil end)
      assert PlaceStudy.estimate(closed, @opts).effect == nil
    end
  end

  test "a closed day before the change does not stop a plan", %{places: places} do
    closed =
      update(places, Map.keys(places), fn day, v ->
        if day == Date.add(@change, -1), do: nil, else: v
      end)

    opts = [changed: @changed, change_date: @change]

    history =
      Map.new(closed, fn {name, values} ->
        {name, Map.filter(values, fn {day, v} -> v && Date.compare(day, @change) == :lt end)}
      end)

    assert [%{reason: nil} | _] = plan = PlaceStudy.plan(history, opts)
    assert plan == PlaceStudy.plan(closed, opts)
  end

  describe "plan/2" do
    test "agrees with estimate and does not read data from the change on", %{places: places} do
      opts = [changed: @changed, change_date: @change]
      plan = PlaceStudy.plan(places, opts)
      assert Enum.map(plan, & &1.weeks) == [2, 4, 8]

      assert plan == PlaceStudy.plan(from_change(places, @changed, 7.0), opts)

      before =
        Map.new(places, fn {name, values} ->
          {name, Map.filter(values, fn {day, _} -> Date.compare(day, @change) == :lt end)}
        end)

      assert plan == PlaceStudy.plan(before, changed: @changed)

      for row <- plan do
        later = PlaceStudy.estimate(places, [{:weeks, row.weeks} | opts])
        assert later.detectable_rise == row.detectable_rise
        assert later.detectable_fall == row.detectable_fall
        assert later.past_periods == row.past_periods
        {low, high} = row.range
        assert low < 0 and high > 0 and high < row.detectable_rise
        assert row.detectable_fall > 0 and row.detectable_fall < row.detectable_rise
      end
    end

    test "is wider when the data is noisier", %{places: places} do
      noisy = update(places, @changed, fn day, v -> v * (1 + 0.5 * rem(day.day * 7, 11) / 11) end)
      [calm] = PlaceStudy.plan(places, changed: @changed, weeks: [2])
      [loud] = PlaceStudy.plan(noisy, changed: @changed, weeks: [2])
      assert loud.detectable_rise > calm.detectable_rise
    end

    test "gives a reason for the lengths the history cannot support", %{places: places} do
      opts = [changed: ["p1"], change_date: Date.add(@first, 460), weeks: [2, 12]]
      [short, long] = PlaceStudy.plan(places, opts)
      assert short.detectable_rise > 0
      assert long.detectable_rise == nil
      assert long.reason =~ "Too few usable past periods"
    end
  end

  test "input that cannot be used raises", %{places: places} do
    plan = fn places, opts -> fn -> PlaceStudy.plan(places, opts) end end

    assert_raise ArgumentError, ~r/must be a map/, plan.(%{}, changed: ["p1"])
    assert_raise ArgumentError, ~r/:changed must be/, plan.(places, [])
    assert_raise ArgumentError, ~r/different/, plan.(places, changed: ["p1", "p1"])
    assert_raise ArgumentError, ~r/unknown places/, plan.(places, changed: ["x"])
    assert_raise ArgumentError, ~r/unknown options/, plan.(places, changed: ["p1"], week: 2)
    assert_raise ArgumentError, ~r/from 1 to 12/, plan.(places, changed: ["p1"], weeks: [13])
    assert_raise ArgumentError, ~r/non-empty list/, plan.(places, changed: ["p1"], weeks: 4)

    assert_raise ArgumentError,
                 ~r/need at least 7 comparison places, got 6/,
                 plan.(places, changed: ~w(p1 p2 p3 p4))

    assert_raise ArgumentError,
                 ~r/no place has a value in the 14 days/,
                 plan.(places, changed: ["p1"], change_date: ~D[2030-01-01])

    assert_raise ArgumentError,
                 ~r/entries must be a Date/,
                 plan.(Map.put(places, "p1", %{"2024-01-01" => 1}), changed: ["p1"])

    assert_raise ArgumentError, ~r/:change_date is required/, fn ->
      PlaceStudy.estimate(places, changed: ["p1"])
    end
  end

  test "weights are zero or more, sum to one and find the right place" do
    rows = [[1.0, -1.0, 2.0, -2.0], [0.0, 1.0, 0.0, -1.0], [3.0, 0.0, -3.0, 0.0]]

    target =
      Enum.zip_with(rows, fn [a, b, _] -> 0.7 * a + 0.3 * b end)

    weights = PlaceStudy.simplex_weights(rows, target)
    assert_in_delta Enum.sum(weights), 1.0, 1.0e-9

    for {w, expected} <- Enum.zip(weights, [0.7, 0.3, 0.0]),
        do: assert_in_delta(w, expected, 1.0e-6)

    # Opposed to every row: still a valid average.
    against = PlaceStudy.simplex_weights(rows, Enum.map(target, &(-&1)))
    assert Enum.all?(against, &(&1 >= 0))
    assert_in_delta Enum.sum(against), 1.0, 1.0e-9
  end

  # Expected values: errors_at(..., 455)["weighted"] in
  # bench/verdict/comparison/measure.py, on the same formula. Only the changed place has
  # gaps: the Python version fills those of comparison places more crudely.
  test "matches the separate Python implementation" do
    [own | others] =
      for i <- 0..5 do
        List.to_tuple(
          for t <- 0..482 do
            if i > 0 or rem(t * 3, 41) != 7 do
              5 + 0.3 * :math.sin((t + 40 * i) / 58) + 0.1 * rem(t + i, 7) +
                0.05 * :math.sin(0.37 * t * t * (i + 1))
            end
          end
        )
      end

    [error] = PlaceStudy.group_errors([own], others, 455, [4])
    assert_in_delta error, 0.17314962149586602, 1.0e-6
  end
end

defmodule BstsNx.PlaceStudyExampleTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureIO

  test "the example plans, then estimates a range that holds the planted effect" do
    path = Path.expand("../../examples/place_study.exs", __DIR__)
    output = capture_io(fn -> Code.eval_file(path) end)

    refute output =~ ~r/no answer|No estimate/
    assert [_, lower, upper] = Regex.run(~r/95% range: +\+([\d.]+)% to \+([\d.]+)%/, output)
    assert String.to_float(lower) < 10.0 and String.to_float(upper) > 10.0
  end
end
