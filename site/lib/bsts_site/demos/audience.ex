defmodule BstsSite.Demos.Audience do
  @moduledoc """
  The TV audience demo: a small station has to say how many people will watch a
  baseball game ten games from now, before it sells the ads.

  Everything is invented: the station, the teams and the audiences. Each game's
  audience is a level that drifts slowly, times an effect for the visiting team,
  times an effect for a 7 pm start, times luck.

  `BstsNx.EventForecast` learns each team's draw and forecasts the game.
  `BstsNx.EventBacktest` replays earlier games and corrects the range. The model
  is told that luck is about ±12% whatever the slider says, as in real use,
  where nobody knows the number. That is what the correction has to make up for.
  """

  alias BstsNx.{EventBacktest, EventForecast}
  alias BstsSite.Demos.{Params, Scenarios, Timing}

  # Slider bounds are the server-side contract: values outside are clamped.
  @luck_range 8..30
  @defaults %{team: "Bears", start: "evening", luck: 20}

  # What each visiting team really does to the audience, in logs. They sum to zero.
  @draws [
    {"Foxes", 0.35},
    {"Bears", 0.20},
    {"Comets", 0.05},
    {"Owls", -0.05},
    {"Herons", -0.20},
    {"Moles", -0.35}
  ]
  @teams Enum.map(@draws, &elem(&1, 0))
  @evening 0.4
  @usual 20_000
  @drift_sd 0.02

  @games 240
  @learn_games 60
  @lead 10
  @recent 60
  @chart_games 40
  @simple_games 5
  @alpha 0.2
  @guessed_luck 0.12
  @seed 7

  def luck_range, do: @luck_range
  def defaults, do: @defaults
  def teams, do: @teams
  def games, do: @games
  def learn_games, do: @learn_games
  def lead, do: @lead
  def chart_games, do: @chart_games
  def simple_games, do: @simple_games
  def guessed_luck, do: round(100 * @guessed_luck)

  @doc """
  The past games and what will really happen at the game being forecast.

  The seeds are fixed, so the luck slider scales the same ups and downs. The luck
  of the coming game depends on which game it is, so some choices end inside the
  range and some outside.
  """
  def scenario(team, start, luck, seed \\ @seed) do
    team = if team in @teams, do: team, else: @defaults.team
    evening = start != "afternoon"
    luck = Params.clamp_int(luck, @luck_range)

    levels =
      (@games + @lead)
      |> Scenarios.noise(@drift_sd, 100 * seed)
      |> Enum.scan(:math.log(@usual), &(&1 + &2))

    shocks = Scenarios.noise(@games, luck / 100, 100 * seed + 1)
    {schedule, _} = Enum.map_reduce(1..@games, :rand.seed_s(:exsss, seed), &matchup/2)

    past =
      [Enum.take(levels, @games), shocks, schedule]
      |> Enum.zip_with(fn [level, shock, game] ->
        Map.put(game, :value, level + effect(game) + shock)
      end)

    next = game(@games + @lead, team, evening)
    choice = 2 * Enum.find_index(@teams, &(&1 == team)) + if(evening, do: 1, else: 0)
    next_luck = 12 |> Scenarios.noise(luck / 100, 100 * seed + 2) |> Enum.at(choice)

    %{
      team: team,
      evening: evening,
      luck: luck,
      past: past,
      next: next,
      actual: viewers(List.last(levels) + effect(next) + next_luck)
    }
  end

  @doc "Everything the page shows for one choice of game and one amount of luck."
  def run(team, start, luck, seed \\ @seed) do
    scenario = scenario(team, start, luck, seed)
    {us, answer} = :timer.tc(fn -> on_host(fn -> answer(scenario.past, scenario.next) end) end)

    scenario
    |> Map.take([:team, :evening, :luck, :actual])
    |> Map.merge(answer)
    |> Map.merge(%{
      recent: scenario.past |> Enum.take(-@chart_games) |> Enum.map(&viewers(&1.value)),
      true_draws: Map.new(@draws, fn {name, draw} -> {name, share(draw)} end),
      execution: %{
        method_used: "EventForecast + EventBacktest",
        elapsed_ms: Timing.elapsed_ms(us)
      }
    })
  end

  defp answer(past, next) do
    # Replay: team effects from the first games only, then every later game
    # forecast from what was known ten games before it.
    replay_settings = settings(Enum.take(past, @learn_games))

    results =
      EventBacktest.run(past, replay_settings,
        lead: @lead,
        from: @learn_games + @lead,
        max_history: @recent
      )

    check = EventBacktest.check_ranges(results, alpha: @alpha)
    scale = EventBacktest.range_scale(results, alpha: @alpha)

    learned = settings(past)

    forecast =
      past
      |> Enum.take(-@recent)
      |> EventForecast.forecast(next, learned ++ [range_scale: scale])

    %{
      estimate: viewers(forecast.mean),
      lower: viewers(forecast.lower),
      upper: viewers(forecast.upper),
      simple: simple(past, next),
      draws: Map.new(learned[:label_effects], fn {name, effect} -> {name, share(effect)} end),
      scale: scale,
      checked: check.count,
      held: %{before: check.uncorrected.held, corrected: check.corrected.held},
      replayed: length(results),
      misses: misses(results, past)
    }
  end

  # Team effects are learned after taking out the start time, or a team that
  # mostly plays in the evening would get the credit for the evening.
  defp settings(games) do
    {evening, afternoon} = Enum.split_with(games, & &1.features.evening)
    gap = mean(evening) - mean(afternoon)

    learned =
      games
      |> Enum.map(&if &1.features.evening, do: %{&1 | value: &1.value - gap}, else: &1)
      |> EventForecast.learn_label_effects(shrinkage: 5)

    [
      obs_var: @guessed_luck * @guessed_luck,
      process_var: @drift_sd * @drift_sd,
      label_effects: learned.effects,
      alpha: @alpha
    ]
  end

  # The guess a person would make: the average of the last few games at the same
  # time of day, from the games already played when the forecast is made.
  defp simple(past, %{time: time, features: features}) do
    games =
      past
      |> Enum.filter(&(&1.time <= time - @lead and &1.features == features))
      |> Enum.take(-@simple_games)
      |> Enum.map(&:math.exp(&1.value))

    round(Enum.sum(games) / length(games))
  end

  # All the misses added up, as a share of all the viewers.
  defp misses(results, past) do
    total = results |> Enum.map(&:math.exp(&1.value)) |> Enum.sum()
    off = fn guess -> Enum.sum(Enum.map(results, &abs(guess.(&1) - :math.exp(&1.value)))) end

    %{
      bsts: off.(&:math.exp(&1.mean)) / total,
      simple: off.(&simple(past, &1)) / total
    }
  end

  # Many small filters of differing lengths: a compiler would build one program
  # per length. The library's plain float version takes about a millisecond each.
  defp on_host(fun) do
    previous = Nx.Defn.default_options(compiler: Nx.Defn.Evaluator)

    try do
      Nx.with_default_backend(Nx.BinaryBackend, fun)
    after
      Nx.Defn.default_options(previous)
    end
  end

  defp matchup(number, rand) do
    {pick, rand} = :rand.uniform_s(length(@teams), rand)
    {coin, rand} = :rand.uniform_s(rand)
    {game(number, Enum.at(@teams, pick - 1), coin < 0.6), rand}
  end

  defp game(number, team, evening),
    do: %{time: number, features: %{evening: evening}, labels: [team]}

  defp effect(%{labels: [team], features: %{evening: evening}}) do
    {_, draw} = List.keyfind(@draws, team, 0)
    draw + if evening, do: @evening, else: 0.0
  end

  defp mean(games), do: Enum.sum(Enum.map(games, & &1.value)) / length(games)
  defp viewers(log), do: round(:math.exp(log))
  defp share(log), do: :math.exp(log) - 1

  @doc "The code this demo runs, shown in the under-the-hood panel."
  def code_snippet do
    ~S"""
    alias BstsNx.{EventBacktest, EventForecast}

    # Audiences are logs, so effects are percentages.
    # past: [%{time: 1, value: 9.87, features: %{evening: true}, labels: ["Bears"]}, ...]
    learned = EventForecast.learn_label_effects(evening_taken_out, shrinkage: 5)

    settings = [
      obs_var: 0.12 * 0.12,
      process_var: 0.02 * 0.02,
      label_effects: learned.effects,
      alpha: 0.2
    ]

    # Forecast each earlier game from what was known 10 games before it. The page
    # uses team effects from the first 60 games here, so no game helps forecast itself.
    results = EventBacktest.run(past, early_settings, lead: 10, from: 70, max_history: 60)
    scale = EventBacktest.range_scale(results, alpha: 0.2)

    forecast =
      EventForecast.forecast(
        Enum.take(past, -60),
        %{features: %{evening: true}, labels: ["Bears"]},
        settings ++ [range_scale: scale]
      )

    {:math.exp(forecast.lower), :math.exp(forecast.mean), :math.exp(forecast.upper)}
    """
  end
end
