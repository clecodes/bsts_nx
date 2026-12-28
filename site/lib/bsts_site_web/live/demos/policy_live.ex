defmodule BstsSiteWeb.Demos.PolicyLive do
  @moduledoc """
  /demos/policy: "Did the policy change anything?"

  An interrupted time series: the same estimator the marketing page uses,
  pointed at a planted *reduction*. The MCMC run sits behind the limiter.
  """
  use BstsSiteWeb, :live_view

  import BstsSite.Format

  alias BstsSite.Demos.Policy
  alias BstsSiteWeb.AsyncDemo

  @impl true
  def mount(_params, _session, socket) do
    defaults = Policy.defaults()
    scenario = Policy.scenario(defaults.reduction, defaults.noise_sd)

    {:ok,
     socket
     |> assign(page_title: "Did the policy change anything?")
     |> assign(scenario: scenario, mcmc: nil)
     |> assign(running: false, busy: false, error: false, revealed: false)
     |> AsyncDemo.open_with_default(:policy_mcmc,
       key: :mcmc,
       work: &default_fit/0,
       apply_cached: fn socket, result -> assign(socket, mcmc: result) end
     )}
  end

  @doc "The default-parameter fit every visitor opens on (also primed at boot)."
  def default_fit do
    defaults = Policy.defaults()
    Policy.fit(defaults.reduction, defaults.noise_sd)
  end

  @impl true
  def handle_event("adjust", %{"reduction" => reduction, "noise" => noise}, socket) do
    scenario = Policy.scenario(reduction, noise)

    # New data invalidates any result and covers the real answer again.
    {:noreply,
     assign(socket, scenario: scenario, mcmc: nil, revealed: false, busy: false, error: false)}
  end

  def handle_event("run_mcmc", _params, socket) do
    %{reduction: reduction, noise_sd: noise_sd} = socket.assigns.scenario

    {:noreply, AsyncDemo.run_guarded(socket, :mcmc, fn -> Policy.fit(reduction, noise_sd) end)}
  end

  def handle_event("reveal_truth", _params, socket) do
    {:noreply, assign(socket, revealed: true)}
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  @impl true
  def handle_async(:mcmc, outcome, socket) do
    {:noreply,
     AsyncDemo.handle_result(socket, outcome,
       page: __MODULE__,
       stale?: fn result, socket ->
         %{reduction: reduction, noise_sd: noise_sd} = socket.assigns.scenario
         result.scenario.reduction != reduction or result.scenario.noise_sd != noise_sd
       end,
       apply_result: fn socket, result -> assign(socket, mcmc: result) end
     )}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} track={:questions}>
      <section class="mx-auto max-w-4xl">
        <.section_heading
          level={1}
          eyebrow="Example: a town's roads"
          title="Did the lower speed limit prevent crashes?"
        >
          A town has about 120 car crashes a month. In January of year 4 it lowers the speed limit
          on every road. Some months were always worse than others, so one good month proves
          nothing. BstsNx looks at the three years before, predicts year 4 as if the speed limit
          had stayed the same, and compares. We made up the crash numbers, so you decide what the
          speed limit really does.
        </.section_heading>

        <form id="policy-controls" phx-change="adjust" class="grid gap-x-10 gap-y-3 sm:grid-cols-2">
          <.param_slider
            name="reduction"
            label="What the lower speed limit really does"
            min={Policy.reduction_range().first}
            max={Policy.reduction_range().last}
            value={@scenario.reduction}
            display={reduction_text(@scenario.reduction)}
          />
          <.param_slider
            name="noise"
            label="Random ups and downs"
            min={Policy.noise_range().first}
            max={Policy.noise_range().last}
            value={@scenario.noise_sd}
            display={"about ±#{@scenario.noise_sd} crashes a month"}
          />
        </form>

        <.figure
          no="1"
          caption={series_caption(@mcmc)}
          execution={@mcmc && @mcmc.execution}
        >
          <:legend>
            <.swatch color={:ink} label="what happened" />
            <.swatch :if={@mcmc} color={:model} label="prediction with the old speed limit" dash />
            <.swatch :if={@mcmc} color={:lift} label="difference" />
            <.swatch
              :if={@mcmc && @revealed}
              color={:truth}
              label="real answer with the old speed limit"
            />
          </:legend>
          <.line_figure
            id="policy-series"
            title="Car crashes per month"
            desc="Monthly crashes over four years. In year 4, after the speed limit is lowered, a dashed line shows the prediction with the old speed limit and shading shows the difference."
            height={300}
            y_label="crashes per month"
            x_ticks={for year <- 1..4, do: {12 * (year - 1), "Jan, year #{year}"}}
            series={series_lines(@scenario, @mcmc) ++ truth_baseline(@scenario, @mcmc && @revealed)}
            bands={series_bands(@scenario, @mcmc)}
            vlines={[%{x: @scenario.pre_end, label: "lower speed limit"}]}
          />
        </.figure>

        <p :if={!@mcmc} class="report-prose text-sm text-(--color-ink-soft)">
          Can you tell just by looking? Year 4 may look different, but some of that is always
          chance. Ask BstsNx below.
        </p>
      </section>

      <section class="mx-auto mt-12 max-w-4xl">
        <.section_heading eyebrow="The answer" title="How many crashes did it prevent?">
          BstsNx learns what a normal month looks like from the three years before the change. Then
          it imagines year 4 with the old speed limit {Policy.num_samples()} times, each time a
          little differently. If the real year 4 had fewer crashes than nearly all of those
          imagined years, the lower speed limit probably helped.
        </.section_heading>

        <div class="flex flex-wrap items-center gap-3">
          <button
            :if={!@running}
            type="button"
            id="policy-run-mcmc"
            phx-click="run_mcmc"
            class="btn btn-primary font-data text-sm"
          >
            Work out the answer
          </button>
          <span
            :if={@running}
            role="status"
            aria-live="polite"
            aria-busy="true"
            class="font-data motion-safe:animate-pulse text-sm text-(--color-ink-soft)"
          >
            Imagining year 4 {Policy.num_samples()} times…
          </span>
          <span :if={@mcmc && !@running} class="font-data text-xs text-(--color-ink-faint)">
            Done. Move a slider to start over.
          </span>
        </div>

        <.verdict_card
          :if={@busy}
          class="mt-4"
          role="status"
          aria-live="polite"
          tone={:warning}
          verdict="The server is busy with other visitors. Try again in a moment."
        >
          <p>We only run a few long calculations at a time, so the site stays quick for everyone.</p>
        </.verdict_card>

        <.verdict_card
          :if={@error}
          class="mt-4"
          role="alert"
          aria-live="polite"
          tone={:warning}
          verdict="Something went wrong on our side. Reload the page to try again."
        />

        <div :if={@mcmc}>
          <.figure
            no="2"
            caption={"Each imagined year gives its own answer to \"how did the lower speed limit change the number of crashes?\" This chart stacks up all #{@mcmc.num_samples} answers. Answers left of zero mean fewer crashes."}
            execution={@mcmc.execution}
          >
            <:legend>
              <.swatch color={:model} label="number of imagined years" />
              <.swatch :if={@revealed} color={:truth} label="real answer" dash />
            </:legend>
            <.histogram
              id="policy-posterior"
              title="Change in crashes over the year, in each imagined year"
              desc="A bar chart of how many imagined years gave each change in crashes, with markers for no effect and, once shown, the real answer."
              x_label="change in crashes over 12 months (left of zero = fewer crashes)"
              values={@mcmc.cumulative_draws}
              bins={24}
              vlines={histogram_vlines(@mcmc, @revealed)}
            />
          </.figure>

          <div class="grid gap-4 sm:grid-cols-[1fr_minmax(240px,0.8fr)]">
            <.verdict_card
              verdict={mcmc_verdict(@mcmc)}
              tone={verdict_tone(@mcmc)}
            >
              <:stat
                label="Change in crashes over the year"
                value={signed(@mcmc.effect.cumulative)}
                hint={"likely between #{signed(@mcmc.effect.cumulative_lower)} and #{signed(@mcmc.effect.cumulative_upper)}"}
              />
              <:stat label="Per month" value={signed(@mcmc.effect.per_period)} />
              <:stat label="In percent" value={pct(@mcmc.effect.relative)} />
            </.verdict_card>

            <.reveal_truth
              revealed={@revealed}
              truth={truth_line(@mcmc.scenario)}
              grade={grade_line(@mcmc)}
            />
          </div>
        </div>

        <p :if={!@mcmc && !@running} class="report-prose mt-4 text-sm text-(--color-ink-soft)">
          You can see the real answer once BstsNx has given its own.
        </p>

        <.section_heading class="mt-12" eyebrow="A bit more detail" title="What can fool it?">
          There is no second town here to compare with, only this town's own past. So if something
          else changed in the same January, such as a new road or a jump in gas prices, BstsNx
          can't tell the two apart. When you can, compare with places where nothing changed, as in <.link
            navigate={~p"/demos/places"}
            class="underline underline-offset-4 text-(--color-model) hover:text-(--color-ink)"
          >the store layout example</.link>.
        </.section_heading>

        <.expert_terms>
          <:term name="Interrupted time series">
            Studying a change by comparing the numbers after it with the numbers before it.
          </:term>
          <:term name="Intervention">The change being studied. Here, the lower speed limit.</:term>
          <:term name="Counterfactual">
            What would have happened with the old speed limit.
          </:term>
          <:term name="95% credible interval">The likely range.</:term>
          <:term name="Posterior distribution">The pile of answers in Chart 2.</:term>
        </.expert_terms>

        <.under_the_hood code={Policy.code_snippet()} />
      </section>

      <section class="mx-auto mt-12 max-w-4xl">
        <div class="grid gap-4 md:grid-cols-2">
          <.cross_link
            navigate={~p"/demos/marketing"}
            eyebrow="Example: an online shop"
            title="Did the ads bring in more orders?"
          >
            The same method, looking for a rise instead of a drop.
          </.cross_link>
          <.cross_link
            navigate={~p"/engine/counterfactual"}
            eyebrow="How it works, step 6"
            title="Predicting what would have happened"
          >
            See the imagined futures drawn one by one.
          </.cross_link>
        </div>
      </section>
    </Layouts.app>
    """
  end

  defp reduction_text(0), do: "nothing at all"
  defp reduction_text(reduction), do: "#{-reduction} fewer crashes a month"

  defp series_lines(scenario, nil) do
    [%{points: scenario.observations, color: :ink, width: 1.5}]
  end

  defp series_lines(scenario, mcmc) do
    [
      %{points: scenario.observations, color: :ink, width: 1.5},
      %{
        points: mcmc.counterfactual_mean,
        x_offset: scenario.pre_end,
        color: :model,
        dash: true,
        width: 2.0
      }
    ]
  end

  # Crashes with the old speed limit, as we made them up. Drawn only after the
  # reveal, in the real-answer color.
  defp truth_baseline(scenario, true) do
    [
      %{
        points: List.duplicate(scenario.truth.baseline, scenario.truth.post_months),
        x_offset: scenario.pre_end,
        color: :truth,
        width: 2.0
      }
    ]
  end

  defp truth_baseline(_scenario, _not_revealed), do: []

  defp series_bands(_scenario, nil), do: []

  defp series_bands(scenario, mcmc) do
    [
      %{
        lower: mcmc.band_lower,
        upper: mcmc.band_upper,
        x_offset: scenario.pre_end,
        fill: "var(--color-model-band)"
      },
      %{
        lower: Enum.drop(scenario.observations, scenario.pre_end),
        upper: mcmc.counterfactual_mean,
        x_offset: scenario.pre_end,
        fill: "var(--color-lift-band)"
      }
    ]
  end

  defp series_caption(nil) do
    "Car crashes per month over four years. The speed limit is lowered in January of year 4."
  end

  defp series_caption(_mcmc) do
    "Car crashes per month. The black line is what happened. The dashed blue line is the " <>
      "prediction with the old speed limit, and the blue shading shows how far off it could " <>
      "easily be. The pink shading is the difference."
  end

  defp mcmc_verdict(%{significant?: true, effect: %{cumulative: cum}}) when cum < 0 do
    "Yes, the lower speed limit probably helped. There were about #{fmt(-cum)} fewer crashes than predicted."
  end

  defp mcmc_verdict(%{significant?: true, effect: %{cumulative: cum}}) do
    "Crashes went up, not down: about #{fmt(cum)} more than predicted."
  end

  defp mcmc_verdict(_mcmc) do
    "Can't tell. This could easily be luck."
  end

  # Prevented accidents are the good outcome here, so a significant
  # reduction gets the effect color; anything else stays neutral.
  defp verdict_tone(%{significant?: true, effect: %{cumulative: cum}}) when cum < 0, do: :lift
  defp verdict_tone(%{significant?: true}), do: :warning
  defp verdict_tone(_), do: :neutral

  defp histogram_vlines(mcmc, revealed) do
    zero = %{x: 0.0, label: "no effect", color: :ink}
    truth = %{x: mcmc.scenario.truth.cumulative_change, label: "real answer", color: :truth}

    if revealed, do: [zero, truth], else: [zero]
  end

  defp truth_line(%{truth: %{change_per_month: change}}) when change == 0.0 do
    "The lower speed limit did nothing. Any difference you see is luck."
  end

  defp truth_line(%{truth: truth}) do
    "The lower speed limit prevented #{trunc(-truth.change_per_month)} crashes a month. " <>
      "Over #{truth.post_months} months, that is #{fmt(-truth.cumulative_change)} crashes."
  end

  defp grade_line(mcmc) do
    truth = mcmc.scenario.truth.cumulative_change
    %{cumulative_lower: lo, cumulative_upper: hi} = mcmc.effect

    if truth >= lo and truth <= hi do
      "BstsNx got it right: the real answer is inside its likely range."
    else
      "BstsNx missed this time: the real answer is outside its likely range. " <>
        "That should happen about 1 time in 20."
    end
  end
end
