defmodule BstsSiteWeb.HubLive do
  @moduledoc """
  The front page. Explains the one idea behind the library with one everyday
  example (a coffee shop puts up a new sign), then adds detail for readers who
  want it, then points to the examples, the explanation and the checks.
  """
  use BstsSiteWeb, :live_view

  import BstsSite.Format

  alias BstsSite.Demos.Hero
  alias BstsSite.Demos.DefaultCache

  @impl true
  def mount(_params, _session, socket) do
    %{prepared: prepared, demo: demo} =
      DefaultCache.get(:hub, fn ->
        prepared = Hero.prepare()
        %{prepared: prepared, demo: Hero.default_run(prepared)}
      end)

    {:ok,
     socket
     |> assign(page_title: "Did it work, or was it just luck?")
     |> assign(prepared: prepared, demo: demo, revealed: false)}
  end

  @impl true
  def handle_event("adjust", %{"lift" => lift, "noise" => noise}, socket) do
    # The decomposition only depends on the pre-campaign data, so it is
    # reused across lift drags and recomputed when the noise level changes.
    demo =
      Hero.run(socket.assigns.prepared, lift, noise,
        decomposition: socket.assigns.demo.decomposition
      )

    {:noreply, assign(socket, demo: demo)}
  end

  def handle_event("reveal_truth", _params, socket) do
    {:noreply, assign(socket, revealed: true)}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <div class="mx-auto max-w-3xl">
        <h1 class="font-display text-4xl font-bold leading-tight sm:text-5xl">
          Did it work, or was it just luck?
        </h1>
        <div class="report-prose mt-5 space-y-4 text-lg text-(--color-ink-soft)">
          <p>
            A coffee shop puts up a new sign. Over the next four weeks, more customers come in.
            Was it the sign, or would they have come anyway?
          </p>
          <p>
            Nobody can rewind time and run those four weeks again without the sign. But you can
            look at the weeks before it, work out what was normal for the shop, and predict what
            would have happened next. Then compare that prediction with what really happened.
          </p>
          <p>
            <strong>That is what BstsNx does.</strong>
            It is free software that makes the prediction, measures the difference, and tells you
            how sure it is. Sometimes the answer is "can't tell", and it says that too.
          </p>
        </div>
      </div>

      <section class="mx-auto mt-12 max-w-4xl">
        <.section_heading eyebrow="Try it" title="The coffee shop's new sign">
          This shop is slowly getting more popular, and it is always quieter at weekends. The sign
          goes up on the Monday of week 13. We made up these numbers, so we know exactly what the
          sign did. BstsNx doesn't. Move the sliders and see whether it works it out.
        </.section_heading>

        <form id="hub-controls" phx-change="adjust" class="mt-5 grid gap-x-10 gap-y-3 sm:grid-cols-2">
          <.param_slider
            name="lift"
            label="What the sign really does"
            min={Hero.lift_range().first}
            max={Hero.lift_range().last}
            value={@demo.lift}
            display={sign_effect(@demo.lift)}
          />
          <.param_slider
            name="noise"
            label="Random ups and downs"
            min={Hero.noise_range().first}
            max={Hero.noise_range().last}
            step={Hero.noise_step()}
            value={@demo.noise_sd}
            display={"about ±#{@demo.noise_sd} customers a day"}
          />
        </form>

        <.figure
          no="1"
          caption="Customers per day for 16 weeks. The black line is what happened. The dashed blue line is what BstsNx predicts would have happened without the sign, using only the 12 weeks before it went up. The blue shading shows how far off that prediction could easily be. The pink shading is the difference."
          execution={@demo.execution}
        >
          <:legend>
            <.swatch color={:ink} label="what happened" />
            <.swatch color={:model} label="prediction without the sign" dash />
            <.swatch color={:lift} label="difference" />
            <.swatch :if={@revealed} color={:truth} label="real answer without the sign" />
          </:legend>
          <.line_figure
            id="hero-chart"
            title="Customers per day, with and without the sign"
            desc="Daily customers for 16 weeks. From week 13, when the sign goes up, a dashed line shows the prediction without the sign, and shading shows the difference."
            height={340}
            y_label="customers per day"
            x_ticks={week_ticks()}
            x_domain={{0, 111}}
            series={
              [
                %{points: @demo.observations, color: :ink, width: 1.5},
                %{
                  points: @demo.counterfactual_mean,
                  x_offset: Hero.pre_end(),
                  color: :model,
                  dash: true,
                  width: 2.0
                }
              ] ++ truth_baseline_series(@demo, @revealed)
            }
            bands={[
              %{
                lower: @demo.band_lower,
                upper: @demo.band_upper,
                x_offset: Hero.pre_end(),
                fill: "var(--color-model-band)"
              },
              %{
                lower: @demo.counterfactual_mean,
                upper: Enum.drop(@demo.observations, Hero.pre_end()),
                x_offset: Hero.pre_end(),
                fill: "var(--color-lift-band)"
              }
            ]}
            vlines={[%{x: Hero.pre_end(), label: "new sign goes up"}]}
          />
        </.figure>

        <% {actual, predicted} = daily_averages(@demo) %>
        <p id="hero-sum" class="report-prose text-(--color-ink)">
          On an average day after the sign went up, <strong>{actual}</strong>
          customers came in. BstsNx predicted <strong>{predicted}</strong>
          without the sign. The difference is <strong>{signed(actual - predicted)} customers a day</strong>.
        </p>

        <div class="mt-5 grid gap-4 sm:grid-cols-[1fr_minmax(240px,0.8fr)]">
          <.verdict_card
            verdict={verdict_line(@demo)}
            tone={if @demo.significant?, do: :lift, else: :neutral}
          >
            <:stat
              label="Extra customers over 4 weeks"
              value={signed(@demo.cumulative.mean)}
              hint={"likely between #{signed(@demo.cumulative.lower)} and #{signed(@demo.cumulative.upper)}"}
            />
          </.verdict_card>

          <.reveal_truth
            revealed={@revealed}
            truth={truth_line(@demo)}
            grade={grade_line(@demo)}
          />
        </div>
      </section>

      <section class="mx-auto mt-14 max-w-4xl">
        <.section_heading eyebrow="A bit more detail" title="How sure is it?">
          Even without a sign, the number of customers goes up and down for no special reason: the
          weather, a road closure, plain chance. So BstsNx never gives just one number. It gives a <strong>likely range</strong>, built to contain the real answer about 19 times out of 20.
          If the whole range is above zero, luck alone is an unlikely explanation. If the range
          includes zero, the sign may have done nothing, and the honest answer is "can't tell".
          Try it: make the sign's effect small and the random ups and downs large.
        </.section_heading>

        <.figure
          no="2"
          caption="The difference on its own, day by day. The line is the best estimate and the shaded area is the likely range. On days when the shaded area includes zero, that day alone doesn't show the sign did anything."
          execution={@demo.execution}
        >
          <:legend>
            <.swatch color={:lift} label="extra customers (estimate)" />
            <.swatch :if={@revealed} color={:truth} label="real answer" />
          </:legend>
          <.line_figure
            id="hero-effect"
            title="Extra customers per day after the sign went up"
            desc="The estimated number of extra customers on each day after the sign went up, with its likely range and a line at zero."
            height={190}
            y_label="extra customers per day"
            x_ticks={week_ticks()}
            x_domain={{0, 111}}
            series={
              [
                %{
                  points: @demo.point_effects.mean,
                  x_offset: Hero.pre_end(),
                  color: :lift,
                  width: 2.0
                }
              ] ++ truth_effect_series(@demo, @revealed)
            }
            bands={[
              %{
                lower: @demo.point_effects.lower,
                upper: @demo.point_effects.upper,
                x_offset: Hero.pre_end(),
                fill: "var(--color-lift-band)"
              }
            ]}
            hlines={[%{y: 0.0, color: :ink}]}
            vlines={[%{x: Hero.pre_end()}]}
          />
        </.figure>

        <.section_heading class="mt-12" title="Where does the prediction come from?">
          BstsNx splits the 12 weeks before the sign into two simple patterns: the shop's slow
          growth, and the weekly rhythm of busy weekdays and quiet weekends. It carries both
          patterns forward and adds them together. That sum is the dashed line in Chart 1.
        </.section_heading>

        <.figure
          no="3"
          caption="The two patterns. Solid lines were learned from the 12 weeks before the sign. Dashed lines carry the same patterns forward."
        >
          <:legend>
            <.swatch color={:model} label="learned" />
            <.swatch color={:model} label="carried forward" dash />
            <.swatch :if={@revealed} color={:truth} label="real pattern" />
          </:legend>
          <.line_figure
            id="hero-trend"
            title="Slow growth"
            desc="The shop's slow growth over the 12 weeks before the sign, carried forward over the 4 weeks after it."
            height={150}
            y_label="slow growth: customers per day"
            x_ticks={week_ticks()}
            x_domain={{0, 111}}
            series={component_series(@demo, :trend, @revealed)}
            vlines={[%{x: Hero.pre_end()}]}
          />
          <.line_figure
            id="hero-weekly"
            title="Weekly rhythm"
            desc="How far each day of the week is above or below the shop's average, learned before the sign and carried forward after it."
            height={150}
            y_label="weekly rhythm: customers above or below average"
            x_ticks={week_ticks()}
            x_domain={{0, 111}}
            series={component_series(@demo, :weekly, @revealed)}
            hlines={[%{y: 0.0, color: :ink}]}
            vlines={[%{x: Hero.pre_end()}]}
          />
        </.figure>

        <.section_heading class="mt-12" title="What can fool it?">
          BstsNx measures how far the numbers moved away from normal. It can't see why. If a rival
          shop closed on the same Monday the sign went up, the extra customers would look exactly
          the same. You still have to ask whether anything else changed at the same time.
        </.section_heading>

        <.expert_terms>
          <:term name="Counterfactual">
            What would have happened without the change. Here, the dashed line.
          </:term>
          <:term name="95% credible interval">
            The likely range.
          </:term>
          <:term name="Causal impact">
            The difference between what happened and the counterfactual, when nothing else can
            explain it.
          </:term>
          <:term name="Trend and seasonality">
            The slow growth, and any pattern that repeats, such as the weekly rhythm.
          </:term>
          <:term name="Bayesian structural time series (BSTS)">
            The name of the whole method: describe a series of numbers over time as a sum of simple
            patterns, and keep track of how unsure you are about each one. It is the "Bsts" in
            BstsNx. "Nx" is the number library it is built on.
          </:term>
        </.expert_terms>

        <.under_the_hood code={Hero.code_snippet()} />
      </section>

      <section class="mx-auto mt-16 max-w-4xl">
        <.section_heading title="Where to go next" />
        <div class="grid gap-4 md:grid-cols-3">
          <.door
            navigate={~p"/demos"}
            eyebrow="Examples"
            title="Seven questions it can answer"
          >
            Did the new store layout sell more? Did the ads work? How much coffee should we order?
            Is the website slowing down? Did a lower speed limit prevent crashes?
          </.door>
          <.door navigate={~p"/engine"} eyebrow="How it works" title="The method in six steps">
            How to tell a real change from luck, one idea per page. You can play with every one.
          </.door>
          <.door navigate={~p"/trust"} eyebrow="Can I trust it?" title="We check its answers">
            We give it problems where we already know the answer and show how often it is right. We
            also list what it can't do.
          </.door>
        </div>
      </section>

      <section class="mx-auto mt-16 max-w-3xl">
        <.section_heading eyebrow="For programmers" title="Use it in your own project">
          BstsNx is a library for the Elixir programming language. There is no account and no
          service. You add it to your own code and call it, the way this website does.
        </.section_heading>
        <.under_the_hood
          code={quick_start_code()}
          title="Asking “did it work?” in one function call"
        />
        <div class="mt-2">
          <.link
            navigate={~p"/start"}
            class="font-data text-sm text-(--color-model) hover:text-(--color-ink) underline underline-offset-4"
          >
            Install it and try the first example →
          </.link>
        </div>
      </section>
    </Layouts.app>
    """
  end

  attr(:navigate, :string, required: true)
  attr(:eyebrow, :string, required: true)
  attr(:title, :string, required: true)
  slot(:inner_block, required: true)

  defp door(assigns) do
    ~H"""
    <.link
      navigate={@navigate}
      class="group block rounded-md border border-(--color-grid) bg-(--color-paper-raised) p-5 transition-colors hover:border-(--color-ink) hover:shadow-sm"
    >
      <div class="font-data text-[0.65rem] uppercase tracking-widest text-(--color-lift)">
        {@eyebrow}
      </div>
      <div class="font-display mt-2 text-xl font-bold">
        {@title} <span class="opacity-0 transition-opacity group-hover:opacity-100">→</span>
      </div>
      <p class="mt-2 text-sm leading-relaxed text-(--color-ink-soft)">
        {render_slot(@inner_block)}
      </p>
    </.link>
    """
  end

  # Week n starts at x = 7 * (n - 1); the sign goes up at the start of week 13.
  defp week_ticks, do: for(week <- 1..15//2, do: {7 * (week - 1), "week #{week}"})

  defp sign_effect(0), do: "nothing at all"
  defp sign_effect(lift), do: "+#{lift} customers a day"

  # Average customers per day after the sign went up: what happened, and what
  # was predicted without it.
  defp daily_averages(demo) do
    actual = Enum.drop(demo.observations, Hero.pre_end())
    {average(actual), average(demo.counterfactual_mean)}
  end

  defp average(values), do: round(Enum.sum(values) / length(values))

  defp verdict_line(%{significant?: true, cumulative: cum}) do
    "Yes, the sign probably worked. It brought in about #{fmt(cum.mean)} extra customers."
  end

  defp verdict_line(%{significant?: false}) do
    "Can't tell. This could easily be luck."
  end

  defp truth_line(%{lift: 0}), do: "The sign did nothing. Any difference you see is luck."

  defp truth_line(%{lift: lift, scenario: %{truth: truth}}) do
    "The sign brought in #{fmt(truth.cumulative_lift)} extra customers over the 4 weeks. " <>
      "The effect built up over the first few days, to #{lift} a day."
  end

  defp grade_line(demo) do
    truth = demo.scenario.truth.cumulative_lift
    %{lower: lo, upper: hi} = demo.cumulative

    if truth >= lo and truth <= hi do
      "BstsNx got it right: the real answer is inside its likely range. The green lines on the charts show what we built into the data."
    else
      "BstsNx missed this time: the real answer is outside its likely range. That should happen about 1 time in 20."
    end
  end

  # The real answer is drawn only after the reveal, and only in green.
  defp truth_baseline_series(_demo, false), do: []

  defp truth_baseline_series(demo, true) do
    truth = demo.scenario.truth
    pre_end = Hero.pre_end()

    baseline =
      Enum.zip_with(Enum.drop(truth.trend, pre_end), Enum.drop(truth.weekly, pre_end), &+/2)

    [%{points: baseline, x_offset: pre_end, color: :truth, width: 1.75, draw: true}]
  end

  defp truth_effect_series(_demo, false), do: []

  defp truth_effect_series(demo, true) do
    [
      %{
        points: demo.scenario.truth.effect,
        x_offset: Hero.pre_end(),
        color: :truth,
        width: 1.75,
        draw: true
      }
    ]
  end

  defp component_series(demo, key, revealed) do
    pre_end = Hero.pre_end()
    points = Map.fetch!(demo.decomposition, key)

    learned = [
      %{points: Enum.take(points, pre_end), color: :model, width: 1.75},
      # Start one day early so the dashed projection joins the solid line.
      %{
        points: Enum.drop(points, pre_end - 1),
        x_offset: pre_end - 1,
        color: :model,
        dash: true,
        width: 1.75
      }
    ]

    if revealed do
      truth = Map.fetch!(demo.scenario.truth, key)
      [%{points: truth, color: :truth, width: 1.25, opacity: 0.9, draw: true} | learned]
    else
      learned
    end
  end

  defp quick_start_code do
    ~S"""
    result =
      BstsNx.CausalImpact.estimate(observations, {1, 84}, {85, 112},
        num_samples: 200,
        burn_in: 100,
        seed: 42
      )

    BstsNx.CausalImpact.summary(result).cumulative_effect
    #=> %{mean: ..., lower: ..., upper: ..., sd: ...}
    """
  end
end
