defmodule BstsSite.Demos.PlaceStudy do
  @moduledoc """
  The place study demo: a chain of 12 stores changes something at a few of them
  and uses the rest as the comparison. 78 weeks of daily sales come before the
  change and 4 weeks after it, with a visitor-controlled effect planted at the
  changed stores.

  `fit/3` runs `BstsNx.PlaceStudy.plan/2` and `estimate/2`. Both are plain
  Elixir on lists, with no sampling, but they replay every earlier week, so the
  page runs them in the limiter-gated lane.
  """

  alias BstsNx.PlaceStudy
  alias BstsSite.Demos.{Params, Scenarios, Timing}

  # Slider bounds are the server-side contract: values outside are clamped.
  @effect_range -30..30
  @changed_range 1..4
  @noise_range 4..16
  @defaults %{effect: 15, changed: 2, noise: 8}

  @stores 12
  @first ~D[2025-01-06]
  @change_date ~D[2026-07-06]
  @weeks 4
  @plan_weeks [2, 4, 8]
  @pre_days 546
  @days @pre_days + 7 * @weeks
  @chart_weeks 26
  @seed 1

  # Monday first.
  @weekday {0.85, 0.85, 0.9, 1.0, 1.25, 1.4, 1.1}

  def effect_range, do: @effect_range
  def changed_range, do: @changed_range
  def noise_range, do: @noise_range
  def defaults, do: @defaults
  def stores, do: @stores
  def weeks, do: @weeks
  def chart_weeks, do: @chart_weeks
  def change_date, do: @change_date

  @doc """
  Daily sales at #{@stores} stores. Every store shares the weekday rhythm and a
  movement that fades over days, such as weather. Each also has its own daily
  noise and its own slow drift, both set by `noise`: without the drift, the
  stores would be far easier to compare than real places are.

  The seeds are fixed, so the sliders change the planted effect, which stores
  get it and how large the noise is, never the noise realization.
  """
  def scenario(effect_param, changed_param, noise_param, seed \\ @seed) do
    effect = Params.clamp_int(effect_param, @effect_range)
    changed_count = Params.clamp_int(changed_param, @changed_range)
    noise = Params.clamp_int(noise_param, @noise_range)

    names = Enum.map(1..@stores, &name/1)
    changed = Enum.take(names, changed_count)
    shared = fading(0.8, 0.05, 100 * seed)

    unchanged_world =
      Map.new(1..@stores, fn number ->
        {name(number), sales(number, shared, noise / 100, seed)}
      end)

    observed =
      Map.new(unchanged_world, fn {name, sales} ->
        lift = if name in changed, do: 1 + effect / 100, else: 1.0

        {name,
         Enum.with_index(sales, fn value, day ->
           round(if day >= @pre_days, do: value * lift, else: value)
         end)}
      end)

    %{
      effect: effect,
      changed_count: changed_count,
      noise: noise,
      changed: changed,
      places: Map.new(observed, fn {name, sales} -> {name, dated(sales)} end),
      chart: %{
        changed: weekly_index(Map.take(observed, changed)),
        others: weekly_index(Map.drop(observed, changed)),
        # What the changed stores would have sold without the change.
        truth: weekly_index(Map.take(unchanged_world, changed)) |> Enum.drop(@chart_weeks)
      }
    }
  end

  @doc """
  The plan made before the change and the estimate made after it. Regenerates
  the scenario from the slider values, so the async task depends only on plain
  numbers. `PlaceStudy` reports no timing of its own, so it is measured here.
  """
  def fit(effect_param, changed_param, noise_param, seed \\ @seed) do
    scenario = scenario(effect_param, changed_param, noise_param, seed)

    {plan_us, plan} =
      :timer.tc(fn ->
        PlaceStudy.plan(scenario.places,
          changed: scenario.changed,
          change_date: @change_date,
          weeks: @plan_weeks
        )
      end)

    {estimate_us, estimate} =
      :timer.tc(fn ->
        PlaceStudy.estimate(scenario.places,
          changed: scenario.changed,
          change_date: @change_date,
          weeks: @weeks
        )
      end)

    %{
      params: params(scenario),
      plan: plan,
      estimate: estimate,
      plan_execution: execution("PlaceStudy.plan", plan_us),
      estimate_execution: execution("PlaceStudy.estimate", estimate_us)
    }
  end

  @doc "The slider values behind a scenario, for telling whether a result is stale."
  def params(scenario), do: Map.take(scenario, [:effect, :changed_count, :noise])

  defp execution(method, us), do: %{method_used: method, elapsed_ms: Timing.elapsed_ms(us)}

  defp name(number), do: "store " <> String.pad_leading("#{number}", 2, "0")

  defp sales(number, shared, noise, seed) do
    size = 200 + 40 * number
    own = Scenarios.noise(@days, noise, 100 * seed + number)
    drift = fading(0.98, 0.15 * noise, 100 * seed + 50 + number)

    [shared, own, drift]
    |> Enum.zip_with(&Enum.sum/1)
    |> Enum.with_index(fn movement, day ->
      size * elem(@weekday, rem(day, 7)) * :math.exp(movement)
    end)
  end

  # Each day keeps `keep` of the day before and adds a new shock.
  defp fading(keep, sd, seed) do
    @days
    |> Scenarios.noise(sd, seed)
    |> Enum.scan(fn shock, level -> keep * level + shock end)
  end

  defp dated(sales) do
    sales |> Enum.with_index(fn value, day -> {Date.add(@first, day), value} end) |> Map.new()
  end

  # Weekly sales for the last weeks of the study, each store set to 100 over the
  # charted weeks before the change, then averaged over the stores.
  defp weekly_index(stores) do
    stores
    |> Enum.map(fn {_name, sales} ->
      weeks =
        sales
        |> Enum.drop(@pre_days - 7 * @chart_weeks)
        |> Enum.chunk_every(7)
        |> Enum.map(&Enum.sum/1)

      usual = (weeks |> Enum.take(@chart_weeks) |> Enum.sum()) / @chart_weeks
      Enum.map(weeks, &(100 * &1 / usual))
    end)
    |> Enum.zip_with(&(Enum.sum(&1) / length(&1)))
  end

  @doc "The code this demo runs, shown in the under-the-hood panel."
  def code_snippet do
    ~S"""
    # places: %{"store 01" => %{~D[2025-01-06] => 214, ...}, "store 02" => ...}
    changed = ["store 01", "store 02"]

    # Before the change. Data from the change date on is ignored.
    BstsNx.PlaceStudy.plan(places,
      changed: changed,
      change_date: ~D[2026-07-06],
      weeks: [2, 4, 8]
    )
    #=> [%{weeks: 2, detectable_rise: ..., detectable_fall: ..., ...}, ...]

    # After it, over the number of weeks agreed beforehand.
    BstsNx.PlaceStudy.estimate(places,
      changed: changed,
      change_date: ~D[2026-07-06],
      weeks: 4
    )
    #=> %{effect: ..., lower: ..., upper: ..., reason: nil, ...}
    """
  end
end
