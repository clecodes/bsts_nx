defmodule BstsSiteWeb.HubLive do
  @moduledoc """
  The hub. Poses the site's one question and answers it live, then opens
  three doors: Questions, Engine, Trust.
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
     |> assign(page_title: "Was it you, or was it noise?")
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
      <div class="mx-auto max-w-3xl text-center">
        <p class="font-data text-xs uppercase tracking-[0.2em] text-(--color-lift)">
          Bayesian structural time series · pure Elixir · built on Nx
        </p>
        <h1 class="font-display mt-3 text-4xl font-bold leading-tight sm:text-5xl">
          The numbers changed.<br />
          <em>Was it you, or was it noise?</em>
        </h1>
        <p class="report-prose mx-auto mt-5 text-(--color-ink-soft)">
          A campaign launches, a policy lands, a server gets upgraded, and the line moves.
          BstsNx tells you whether it moved <em>because of you</em>, with honest uncertainty.
          You're watching it work right now: the figure below is computed by this server
          on every drag of a slider.
        </p>
      </div>

      <section class="mx-auto mt-10 max-w-4xl">
        <div class="report-prose text-sm text-(--color-ink-soft)">
          We generated sixteen weeks of daily website traffic that grows slowly and
          breathes with the week, then <strong>planted</strong>
          a campaign effect after 84 untreated days, ramping in the way real carry-over
          effects do.
          The model is never shown the truth. It learns the trend, the weekly rhythm and
          the noise from the days before the campaign, projects what <em>should</em>
          have happened, and measures the gap. Shrink the effect, turn up the noise, and
          watch the model honestly refuse to be sure when the signal drowns.
        </div>

        <form id="hub-controls" phx-change="adjust" class="mt-5 grid gap-x-10 gap-y-3 sm:grid-cols-2">
          <.param_slider
            name="lift"
            label="Planted campaign effect"
            min={Hero.lift_range().first}
            max={Hero.lift_range().last}
            value={@demo.lift}
            display={"+#{@demo.lift} visits/day"}
          />
          <.param_slider
            name="noise"
            label="Noise in the world"
            min={Hero.noise_range().first}
            max={Hero.noise_range().last}
            step={Hero.noise_step()}
            value={@demo.noise_sd}
            display={"sd #{@demo.noise_sd}"}
          />
        </form>

        <.figure
          no="1"
          caption="Daily traffic against the counterfactual the model projected without seeing a single campaign day. The dashed line carries the trend and the weekly rhythm forward; the magenta gap is the estimated effect."
          execution={@demo.execution}
        >
          <:legend>
            <.swatch color={:ink} label="observed" />
            <.swatch color={:model} label="counterfactual" dash />
            <.swatch color={:lift} label="estimated lift" />
            <.swatch :if={@revealed} color={:truth} label="planted no-campaign world" />
          </:legend>
          <.line_figure
            id="hero-chart"
            title="Traffic and projected counterfactual"
            desc="Observed daily traffic is compared with the model's counterfactual for the campaign window; shaded regions show uncertainty and estimated lift."
            height={340}
            y_label="visits/day"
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
            vlines={[%{x: Hero.pre_end(), label: "campaign starts"}]}
          />
        </.figure>

        <.figure
          no="2"
          caption="The gap on its own: observed minus counterfactual for each campaign day, with its 95% interval. Where the band clears the zero line, that day's lift is distinguishable from noise."
          execution={@demo.execution}
        >
          <:legend>
            <.swatch color={:lift} label="estimated daily effect" />
            <.swatch :if={@revealed} color={:truth} label="planted effect" />
          </:legend>
          <.line_figure
            id="hero-effect"
            title="Estimated campaign effect per day"
            desc="The pointwise effect estimate over the campaign window with a 95% interval around it and a reference line at zero."
            height={190}
            y_label="visits/day above counterfactual"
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

        <.figure
          no="3"
          caption="What the model learned from the first 84 days, pulled apart: a slow trend and a seven-day rhythm. Solid is estimated from data; dashed is the same structure rolled forward with no data at all. Add the two dashed lines and you get the counterfactual in Fig. 1."
        >
          <:legend>
            <.swatch color={:model} label="learned" />
            <.swatch color={:model} label="projected" dash />
            <.swatch :if={@revealed} color={:truth} label="planted structure" />
          </:legend>
          <.line_figure
            id="hero-trend"
            title="Learned trend"
            desc="The smoothed trend over the pre-campaign days and its projection across the campaign window."
            height={150}
            y_label="trend · visits/day"
            x_domain={{0, 111}}
            series={component_series(@demo, :trend, @revealed)}
            vlines={[%{x: Hero.pre_end()}]}
          />
          <.line_figure
            id="hero-weekly"
            title="Learned weekly rhythm"
            desc="The smoothed seven-day seasonal component over the pre-campaign days and its projection across the campaign window."
            height={150}
            y_label="weekly rhythm · visits/day around the trend"
            x_domain={{0, 111}}
            series={component_series(@demo, :weekly, @revealed)}
            hlines={[%{y: 0.0, color: :ink}]}
            vlines={[%{x: Hero.pre_end()}]}
          />
        </.figure>

        <div class="grid gap-4 sm:grid-cols-[1fr_minmax(240px,0.8fr)]">
          <.verdict_card
            verdict={verdict_line(@demo)}
            tone={if @demo.significant?, do: :lift, else: :neutral}
          >
            <:stat
              label="Cumulative effect"
              value={"#{signed(@demo.cumulative.mean)} visits"}
              hint={"95% CI [#{fmt(@demo.cumulative.lower)}, #{fmt(@demo.cumulative.upper)}]"}
            />
            <:stat label="Relative lift" value={pct(@demo.relative.mean)} />
            <:stat label="Campaign window" value={"#{@demo.scenario.truth.post_days} days"} />
          </.verdict_card>

          <.reveal_truth
            revealed={@revealed}
            truth={"Planted: ramps to +#{trunc(@demo.scenario.truth.lift_per_day)} visits/day, #{signed(@demo.scenario.truth.cumulative_lift)} cumulative."}
            grade={grade_line(@demo)}
          />
        </div>

        <.under_the_hood code={Hero.code_snippet()} />
      </section>

      <section class="mt-16">
        <div class="text-center">
          <.mantra class="justify-center" />
          <p class="report-prose mx-auto mt-3 text-sm text-(--color-ink-soft)">
            One method underneath everything here: <strong>decompose</strong>
            the series into
            structure and noise, <strong>project</strong>
            the structure forward, <strong>compare</strong>
            the projection with what actually happened.
            Every page on this site is that sentence, asked a different way.
          </p>
        </div>

        <div class="mt-8 grid gap-4 md:grid-cols-3">
          <.door
            navigate={~p"/demos"}
            eyebrow="I have a question"
            title="Six questions, answered live"
          >
            Did the change at those stores work? Did the campaign? Which TV spot earns credit?
            How much stock do we need? Is this spike real? Did the policy do anything?
          </.door>
          <.door navigate={~p"/engine"} eyebrow="How does it work?" title="Open the engine">
            Six short chapters from "noise lies to you" to the world that didn't happen, with a Gibbs sampler you can watch converge along the way. Every figure is alive.
          </.door>
          <.door navigate={~p"/trust"} eyebrow="Should I trust it?" title="Grade the homework">
            We plant truths and grade the model against them, run placebo tests, and say
            plainly what this library doesn't do yet.
          </.door>
        </div>
      </section>

      <section class="mx-auto mt-16 max-w-3xl">
        <.section_heading eyebrow="For Elixir engineers" title="It's a library, not a service.">
          Everything on this site is <code>BstsNx</code>
          running inside a Phoenix app, the same calls you'd make from your own code.
        </.section_heading>
        <.under_the_hood
          code={quick_start_code()}
          title="The sixty-second version"
        />
        <div class="mt-2">
          <.link
            navigate={~p"/start"}
            class="font-data text-sm text-(--color-model) hover:text-(--color-ink) underline underline-offset-4"
          >
            Install &amp; full quick start →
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

  defp verdict_line(%{significant?: true, cumulative: cum}) do
    "Yes. The campaign added about #{fmt(cum.mean)} visits."
  end

  defp verdict_line(%{significant?: false}) do
    "Honestly? Can't tell. The interval straddles zero."
  end

  defp grade_line(demo) do
    truth = demo.scenario.truth.cumulative_lift
    %{lower: lo, upper: hi} = demo.cumulative

    if truth >= lo and truth <= hi do
      "The planted truth sits inside the model's 95% interval. Recovered. The green lines now on the figures are the structure and effect we planted."
    else
      "The planted truth fell outside the 95% interval this time; that should be rare. Intervals are promises about the long run, not every draw; see the calibration page."
    end
  end

  # Planted ground truth is drawn only after the reveal, and only in green.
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
