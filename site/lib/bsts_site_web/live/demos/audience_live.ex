defmodule BstsSiteWeb.Demos.AudienceLive do
  @moduledoc """
  /demos/audience: "How many people will watch the game?"

  A made-up TV station forecasts one baseball game ten games ahead with
  `BstsNx.EventForecast`, and corrects its range with `BstsNx.EventBacktest`.
  Fast enough to run again on every change of the controls.
  """
  use BstsSiteWeb, :live_view

  import BstsSite.Format

  alias BstsSite.Demos.{Audience, DefaultCache}

  @impl true
  def mount(_params, _session, socket) do
    demo =
      DefaultCache.get(:audience, fn ->
        %{team: team, start: start, luck: luck} = Audience.defaults()
        Audience.run(team, start, luck)
      end)

    {:ok,
     assign(socket,
       page_title: "How many people will watch the game?",
       demo: demo,
       form: controls(demo),
       revealed: false
     )}
  end

  @impl true
  def handle_event("adjust", %{"team" => team, "start" => start, "luck" => luck}, socket) do
    # A different game has a different real answer, so hide it again.
    demo = Audience.run(team, start, luck)
    {:noreply, assign(socket, demo: demo, form: controls(demo), revealed: false)}
  end

  def handle_event("reveal_truth", _params, socket) do
    {:noreply, assign(socket, revealed: true)}
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} track={:questions}>
      <section class="mx-auto max-w-4xl">
        <.section_heading
          level={1}
          eyebrow="Example: a small TV station"
          title="How many people will watch the game?"
        >
          A TV station shows its town's baseball games. It sells the ads {Audience.lead()} games
          ahead, so it has to say how many people will watch before anyone has. Some visiting teams
          draw a crowd, and more people watch at 7 pm than at 1 pm. BstsNx looks at the last {Audience.games()} games and predicts the one you pick. We made up the station, the teams
          and the audiences, so we know how many really watched.
        </.section_heading>

        <.form
          for={@form}
          id="audience-controls"
          phx-change="adjust"
          class="mt-5 grid gap-x-10 gap-y-3 sm:grid-cols-3"
        >
          <label class="block">
            <span class="font-data text-[0.7rem] uppercase tracking-wider text-(--color-ink-soft)">
              Visiting team
            </span>
            <select
              id={@form[:team].id}
              name={@form[:team].name}
              class="select select-sm mt-1 w-full font-data text-sm"
            >
              <option
                :for={team <- Audience.teams()}
                value={team}
                selected={team == @form[:team].value}
              >
                {team}
              </option>
            </select>
          </label>
          <label class="block">
            <span class="font-data text-[0.7rem] uppercase tracking-wider text-(--color-ink-soft)">
              Start time
            </span>
            <select
              id={@form[:start].id}
              name={@form[:start].name}
              class="select select-sm mt-1 w-full font-data text-sm"
            >
              <option value="afternoon" selected={@form[:start].value == "afternoon"}>1 pm</option>
              <option value="evening" selected={@form[:start].value == "evening"}>7 pm</option>
            </select>
          </label>
          <.param_slider
            name={@form[:luck].name}
            label="Random ups and downs"
            min={Audience.luck_range().first}
            max={Audience.luck_range().last}
            value={@form[:luck].value}
            display={"about ±#{@demo.luck}% a game"}
          />
        </.form>

        <.figure
          no="1"
          caption={"Each black dot is one of the last #{Audience.chart_games()} games. The blue dot is the prediction for the game you picked, #{Audience.lead()} games from now. The blue shading is the likely range, built to hold the real answer about 8 times in 10."}
          execution={@demo.execution}
        >
          <:legend>
            <.swatch color={:ink} label="people who watched" />
            <.swatch color={:model} label="prediction and likely range" />
            <.swatch :if={@revealed} color={:truth} label="real answer" />
          </:legend>
          <.line_figure
            id="audience-games"
            title="Viewers at past games, and the prediction for the next one"
            desc="Dots for the audience of each recent game, then the predicted audience of a coming game with its likely range, and the real audience once shown."
            height={320}
            y_label="viewers"
            x_domain={{-1, Audience.chart_games() + Audience.lead() + 2}}
            x_ticks={x_ticks()}
            markers={markers(@demo, @revealed)}
            bands={[
              %{
                lower: [@demo.lower, @demo.lower, @demo.lower],
                upper: [@demo.upper, @demo.upper, @demo.upper],
                x_offset: next_x() - 1
              }
            ]}
            vlines={[%{x: Audience.chart_games() - 0.5, label: "today"}]}
          />
        </.figure>

        <div class="grid gap-4 sm:grid-cols-[1fr_minmax(240px,0.8fr)]">
          <.verdict_card
            tone={:neutral}
            verdict={"About #{people(@demo.estimate)} people will probably watch, and likely between #{people(@demo.lower)} and #{people(@demo.upper)}."}
          >
            <p>
              The station could promise advertisers the middle number, but it would fall short about
              half the time. The low end is the safer promise: the audience should be smaller than
              that only about 1 time in 10.
            </p>
            <:stat label="Prediction" value={people(@demo.estimate)} />
            <:stat label="Safer promise" value={people(@demo.lower)} hint="the low end" />
            <:stat
              label="Simple guess"
              value={people(@demo.simple)}
              hint={"average of the last #{Audience.simple_games()} games at #{clock(@demo)}"}
            />
          </.verdict_card>

          <.reveal_truth
            revealed={@revealed}
            truth={"#{people(@demo.actual)} people watched the #{@demo.team} game at #{clock(@demo)}."}
            grade={grade_line(@demo)}
          />
        </div>
      </section>

      <section class="mx-auto mt-12 max-w-4xl">
        <.section_heading eyebrow="Where it comes from" title="Which teams draw a crowd?">
          The simple guess doesn't know who is playing. BstsNx works out what each visiting team
          usually adds or takes away. It takes out the start time first, so a team that happened to
          play more evening games doesn't get the credit for the evening.
        </.section_heading>

        <.figure
          no="2"
          caption="How much each visiting team changes the audience, compared with an average game. This is worked out from the past games only."
        >
          <:legend>
            <.swatch color={:lift} label="estimate" />
            <.swatch :if={@revealed} color={:truth} label="real answer" />
          </:legend>
          <.bar_figure
            id="audience-teams"
            title="What each visiting team adds or takes away"
            desc="One bar for each team with its estimated effect on the audience in percent, and the real effect once shown."
            items={team_items(@demo, @revealed)}
            unit="%"
            height={if @revealed, do: 360, else: 220}
          />
        </.figure>
      </section>

      <section class="mx-auto mt-12 max-w-4xl">
        <.section_heading eyebrow="Checking itself" title="Does the likely range hold?">
          To make a range, BstsNx has to be told how big the random ups and downs are. In real life
          nobody knows. Here we always tell it ±{Audience.guessed_luck()}%, even when you set the
          slider to something else. So it checks. It goes back to {@demo.replayed} earlier games,
          predicts each one using only what was known {Audience.lead()} games before, and counts how
          often it was right. Then it makes the range wider or narrower to fit.
        </.section_heading>

        <.figure
          no="3"
          caption={"How often the real audience was inside the likely range, over #{@demo.checked} earlier games. Each range was corrected using only games that were already over."}
          execution={@demo.execution}
        >
          <:legend>
            <.swatch color={:ink} label="what was promised" />
            <.swatch color={:model} label="what happened" />
          </:legend>
          <.bar_figure
            id="audience-ranges"
            title="How often the likely range held"
            desc="Three bars: the promised 80 percent, the share that held before the correction, and the share that held after it."
            items={[
              %{label: "promised", value: 80.0, color: :ink},
              %{label: "before correcting", value: percent(@demo.held.before), color: :model},
              %{label: "after correcting", value: percent(@demo.held.corrected), color: :model}
            ]}
            unit="%"
            height={150}
          />
        </.figure>

        <.verdict_card tone={:neutral} verdict={range_line(@demo)}>
          <p>
            The correction changes how wide the range is. It can't make the prediction itself any
            better. Try moving the random ups and downs all the way up.
          </p>
          <:stat
            label="How far off BstsNx was"
            value={pct_plain(@demo.misses.bsts, 0)}
            hint={"of the audience, over #{@demo.replayed} earlier games"}
          />
          <:stat
            label="How far off the simple guess was"
            value={pct_plain(@demo.misses.simple, 0)}
            hint="over the same games"
          />
        </.verdict_card>
      </section>

      <section class="mx-auto mt-12 max-w-4xl">
        <.section_heading eyebrow="A bit more detail" title="What could go wrong in real life?">
          We made this data to fit the method: every team has one steady effect, and the crowd grows
          or shrinks slowly. Real audiences are messier, and the simple guess can win. Check on your
          own past events before you rely on it.
        </.section_heading>
        <div class="report-prose text-(--color-ink-soft)">
          <ul class="my-3 list-disc space-y-1 pl-5">
            <li>
              A final, a snowstorm or a big story on another channel isn't in the list of past
              games, so the range can't allow for it.
            </li>
            <li>A team seen only once or twice gets a small effect until there is more to go on.</li>
            <li>
              The prediction may only use what was known when the ads were sold. Using anything
              later makes a test look better than it is.
            </li>
          </ul>
          <p>
            The same method works for other things that happen one at a time, such as concerts,
            matches or product launches.
          </p>
        </div>

        <.expert_terms>
          <:term name="Event forecast">
            A prediction for one thing that happens on its own, instead of for every day.
          </:term>
          <:term name="Label effect, with shrinkage">
            What a visiting team adds or takes away. It is pulled towards zero when there are few
            games to learn from.
          </:term>
          <:term name="80% prediction interval">The likely range.</:term>
          <:term name="Backtest">
            Going back to earlier games and predicting them as if they hadn't happened yet.
          </:term>
          <:term name="Split conformal calibration">
            Setting the width of the range from the size of past misses.
          </:term>
          <:term name="Weighted absolute percentage error (WAPE)">
            All the misses added up, divided by all the viewers. This is "how far off" above.
          </:term>
        </.expert_terms>

        <.under_the_hood code={Audience.code_snippet()} />
      </section>

      <section class="mx-auto mt-12 max-w-4xl">
        <div class="grid gap-4 md:grid-cols-3">
          <.cross_link
            navigate={~p"/demos/demand"}
            eyebrow="Example: a shop's next order"
            title="How much coffee should we order?"
          >
            Predicting something that happens every day, instead of one event.
          </.cross_link>
          <.cross_link
            navigate={~p"/demos/tv"}
            eyebrow="Example: three TV ads"
            title="Which TV ad brought in the most visitors?"
          >
            The other side of the deal: what the ads did for the company that bought them.
          </.cross_link>
          <.cross_link
            navigate={~p"/trust/calibration"}
            eyebrow="Can I trust it?"
            title="Five tests where we know the answer"
          >
            How often is the real answer inside the likely range?
          </.cross_link>
        </div>
      </section>
    </Layouts.app>
    """
  end

  # Built from the demo, not the raw params, so it shows the values after clamping.
  defp controls(demo) do
    start = if demo.evening, do: "evening", else: "afternoon"
    to_form(%{"team" => demo.team, "start" => start, "luck" => demo.luck})
  end

  # Past games sit at 0..39. The coming game is `lead` games after the last one.
  defp next_x, do: Audience.chart_games() - 1 + Audience.lead()

  defp x_ticks do
    past = for ago <- [30, 20, 10], do: {Audience.chart_games() - ago, "#{ago} games ago"}
    past ++ [{next_x(), "your game"}]
  end

  defp markers(demo, revealed) do
    past = for {viewers, x} <- Enum.with_index(demo.recent), do: %{x: x, y: viewers, color: :ink}
    next = [%{x: next_x(), y: demo.estimate, color: :model}]
    real = if revealed, do: [%{x: next_x(), y: demo.actual, color: :truth}], else: []
    past ++ next ++ real
  end

  defp team_items(demo, revealed) do
    Enum.flat_map(Audience.teams(), fn team ->
      real = %{label: "#{team}, real", value: percent(demo.true_draws[team]), color: :truth}
      estimate = %{label: team, value: percent(demo.draws[team]), color: :lift}
      if revealed, do: [estimate, real], else: [estimate]
    end)
  end

  defp percent(share), do: Float.round(100.0 * share, 1)

  defp clock(%{evening: true}), do: "7 pm"
  defp clock(%{evening: false}), do: "1 pm"

  @doc "Viewers to the nearest hundred, with a thousands comma."
  def people(count) do
    rounded = 100 * round(count / 100)
    thousands = div(rounded, 1000)
    rest = rounded |> rem(1000) |> Integer.to_string() |> String.pad_leading(3, "0")
    if thousands == 0, do: "#{rounded}", else: "#{thousands},#{rest}"
  end

  @doc "Whether the real audience was inside the range, and which guess was closer."
  def grade_line(%{actual: actual, lower: lower, upper: upper} = demo) do
    range =
      if actual >= lower and actual <= upper do
        "BstsNx got it right: the real answer is inside its likely range."
      else
        "BstsNx missed this time: the real answer is outside its likely range. That should " <>
          "happen about 1 time in 5. Pick other games and count."
      end

    closer =
      if abs(demo.estimate - actual) <= abs(demo.simple - actual),
        do: "Its prediction was at least as close as the simple guess.",
        else: "The simple guess was closer for this game."

    range <> " " <> closer
  end

  @doc "What the correction did to the width of the range."
  def range_line(%{scale: scale}) do
    cond do
      scale > 1.05 ->
        "The first ranges were too narrow, so BstsNx made them #{fmt1(scale)} times as wide."

      scale < 0.95 ->
        "The first ranges were wider than they needed to be, so BstsNx made them #{fmt1(scale)} times as wide."

      true ->
        "The first ranges were already about right, so BstsNx left them almost the same."
    end
  end
end
