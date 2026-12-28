defmodule BstsSiteWeb.Demos.PlaceStudyLive do
  @moduledoc """
  /demos/places: "Did the change at those stores work?"

  A chain changes something at a few of its stores. `BstsNx.PlaceStudy` says
  beforehand how small an effect the data could detect, and afterwards how large
  the effect plausibly was. It gives an estimate and a range, never a yes or no.
  """
  use BstsSiteWeb, :live_view

  import BstsSite.Format

  alias BstsSite.Demos.PlaceStudy
  alias BstsSiteWeb.AsyncDemo

  @results_path "/blob/main/bench/results/2026-12-26-place-study.md"

  @impl true
  def mount(_params, _session, socket) do
    defaults = PlaceStudy.defaults()

    {:ok,
     socket
     |> assign(page_title: "Did the change at those stores work?")
     |> assign(results_url: Application.get_env(:bsts_site, :github_url) <> @results_path)
     |> assign(
       scenario: PlaceStudy.scenario(defaults.effect, defaults.changed, defaults.noise),
       study: nil
     )
     |> assign(running: false, busy: false, error: false, revealed: false)
     |> AsyncDemo.open_with_default(:place_study,
       key: :study,
       work: &default_fit/0,
       apply_cached: fn socket, result -> assign(socket, study: result) end
     )}
  end

  @doc "The default-parameter study every visitor opens on (also primed at boot)."
  def default_fit do
    defaults = PlaceStudy.defaults()
    PlaceStudy.fit(defaults.effect, defaults.changed, defaults.noise)
  end

  @impl true
  def handle_event(
        "adjust",
        %{"effect" => effect, "changed" => changed, "noise" => noise},
        socket
      ) do
    # New data invalidates the study and reseals the answer key.
    {:noreply,
     assign(socket,
       scenario: PlaceStudy.scenario(effect, changed, noise),
       study: nil,
       revealed: false,
       busy: false,
       error: false
     )}
  end

  def handle_event("run_study", _params, socket) do
    %{effect: effect, changed_count: changed, noise: noise} = socket.assigns.scenario

    {:noreply,
     AsyncDemo.run_guarded(socket, :study, fn -> PlaceStudy.fit(effect, changed, noise) end)}
  end

  def handle_event("reveal_truth", _params, socket) do
    {:noreply, assign(socket, revealed: true)}
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  @impl true
  def handle_async(:study, outcome, socket) do
    {:noreply,
     AsyncDemo.handle_result(socket, outcome,
       page: __MODULE__,
       stale?: fn result, socket ->
         result.params != PlaceStudy.params(socket.assigns.scenario)
       end,
       apply_result: fn socket, result -> assign(socket, study: result) end
     )}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} track={:questions}>
      <section class="mx-auto max-w-4xl">
        <.section_heading
          level={1}
          eyebrow="Did the change at those stores work?"
          title="Change a few stores. Compare them with the rest."
        >
          A chain of {PlaceStudy.stores()} stores tries something new at a few of them. The other
          stores live through the same weather, holidays and slow weeks, so they show what
          would probably have happened anyway. We generated the sales and planted an effect at
          the changed stores. You choose how large it is, how many stores get it, and how
          erratic each store is.
        </.section_heading>
        <.mantra active={:compare} class="mb-4" />

        <form id="places-controls" phx-change="adjust" class="grid gap-x-10 gap-y-3 sm:grid-cols-3">
          <.param_slider
            name="effect"
            label="Planted effect"
            min={PlaceStudy.effect_range().first}
            max={PlaceStudy.effect_range().last}
            value={@scenario.effect}
            display={"#{signed(@scenario.effect)}%"}
          />
          <.param_slider
            name="changed"
            label="Stores changed"
            min={PlaceStudy.changed_range().first}
            max={PlaceStudy.changed_range().last}
            value={@scenario.changed_count}
            display={"#{@scenario.changed_count} of #{PlaceStudy.stores()}"}
          />
          <.param_slider
            name="noise"
            label="Noise at each store"
            min={PlaceStudy.noise_range().first}
            max={PlaceStudy.noise_range().last}
            value={@scenario.noise}
            display={"#{@scenario.noise}% a day"}
          />
        </form>

        <.figure
          no="1"
          caption={"Weekly sales, averaged over the stores in each group. 100 is each store's average over the #{PlaceStudy.chart_weeks()} weeks shown before the change. The dashed rule marks the change."}
        >
          <:legend>
            <.swatch color={:ink} label="changed stores" />
            <.swatch color={:ink} label="other stores" dash />
            <.swatch :if={@revealed} color={:truth} label="changed stores, had nothing changed" />
          </:legend>
          <.line_figure
            id="places-series"
            title="Weekly sales at changed and unchanged stores"
            desc="Two lines of indexed weekly sales, one for the changed stores and one for the others, before and after the change."
            height={300}
            y_label="usual week = 100"
            series={series_lines(@scenario, @revealed)}
            vlines={[%{x: PlaceStudy.chart_weeks(), label: "change"}]}
          />
        </.figure>
        <p class="report-prose text-sm text-(--color-ink-soft)">
          The dashed line is a plain average, drawn for the eye. The study does not use it: it
          gives each comparison store its own weight, fitted to the half year before the change.
        </p>
      </section>

      <section class="mx-auto mt-12 max-w-4xl">
        <.section_heading eyebrow="The study" title="Plan first, then estimate">
          <code>PlaceStudy.plan</code>
          works from the sales before the change. It pretends the change happened in each
          earlier week, when nothing did, and sees how far off it would have been.
          <code>PlaceStudy.estimate</code>
          then measures the {PlaceStudy.weeks()} weeks after the real change against that same
          record of past errors.
        </.section_heading>

        <div class="flex flex-wrap items-center gap-3">
          <button
            :if={!@running}
            type="button"
            id="places-run"
            phx-click="run_study"
            class="btn btn-primary font-data text-sm"
          >
            Run the study
          </button>
          <span
            :if={@running}
            role="status"
            aria-live="polite"
            aria-busy="true"
            class="font-data motion-safe:animate-pulse text-sm text-(--color-ink-soft)"
          >
            Replaying every earlier week on this server…
          </span>
          <span :if={@study && !@running} class="font-data text-xs text-(--color-ink-faint)">
            Done. Move a slider to start over.
          </span>
        </div>

        <.verdict_card
          :if={@busy}
          class="mt-4"
          role="status"
          aria-live="polite"
          tone={:warning}
          verdict="The server is busy with other visitors' runs. Try again in a moment."
        >
          <p>Longer computations are limited to a few at a time so the demo stays responsive.</p>
        </.verdict_card>

        <.verdict_card
          :if={@error}
          class="mt-4"
          role="alert"
          aria-live="polite"
          tone={:warning}
          verdict="This computation failed on our end and has been logged. Reload to try again."
        />

        <div :if={@study}>
          <h3 class="font-display mt-8 text-xl font-bold">Before: what could this data show?</h3>
          <.figure
            no="2"
            caption="The smallest rise each length of study would detect about 80% of the time. It uses no sales from after the change, so the planted effect cannot influence it."
            execution={@study.plan_execution}
          >
            <:legend>
              <.swatch color={:model} label="smallest detectable rise" />
            </:legend>
            <.bar_figure
              id="places-plan"
              title="Smallest detectable rise by study length"
              desc="One bar for each study length of 2, 4 and 8 weeks. Shorter bars mean smaller effects can be detected."
              items={plan_items(@study.plan)}
              unit="%"
              height={150}
            />
          </.figure>
          <p class="report-prose text-sm text-(--color-ink-soft)">
            This is the time to decide whether the study is worth running. Try changing more
            stores, or calmer ones, and see what that buys. A longer study does not always help,
            because stores drift apart.
          </p>

          <h3 class="font-display mt-8 text-xl font-bold">
            After {PlaceStudy.weeks()} weeks: how large was the effect?
          </h3>
          <.figure
            no="3"
            caption="The estimated change in sales at the changed stores. The thin black line is the 95% range."
            execution={@study.estimate_execution}
          >
            <:legend>
              <.swatch color={:lift} label="estimated effect" />
              <.swatch :if={@revealed} color={:truth} label="planted effect" />
            </:legend>
            <.bar_figure
              id="places-estimate"
              title="Estimated effect with its 95% range"
              desc="The estimated percentage change in sales with its 95% range, and the planted effect once revealed."
              items={estimate_items(@study.estimate, @scenario, @revealed)}
              unit="%"
              height={if @revealed, do: 120, else: 80}
            />
          </.figure>

          <div class="grid gap-4 sm:grid-cols-[1fr_minmax(240px,0.8fr)]">
            <.verdict_card
              verdict={summary_line(@study.estimate)}
              tone={if clear?(@study.estimate), do: :lift, else: :neutral}
            >
              <:stat
                label="Estimated effect"
                value={pct(@study.estimate.effect)}
                hint={"95% range #{pct(@study.estimate.lower)} to #{pct(@study.estimate.upper)}"}
              />
              <:stat
                label="Detectable, from the plan"
                value={"#{pct(@study.estimate.detectable_rise)} or #{pct(-@study.estimate.detectable_fall)}"}
              />
            </.verdict_card>

            <.reveal_truth
              revealed={@revealed}
              truth={truth_line(@scenario)}
              grade={grade_line(@study.estimate, @scenario)}
            />
          </div>
        </div>

        <p :if={!@study && !@running} class="report-prose mt-4 text-sm text-(--color-ink-soft)">
          The answer key stays sealed until the study has committed to an estimate.
        </p>

        <.under_the_hood code={PlaceStudy.code_snippet()} />
      </section>

      <section class="mx-auto mt-12 max-w-4xl">
        <.section_heading eyebrow="On real data" title="When to believe the range">
          The sales above are synthetic. On real data, the method was <.link
            href={@results_url}
            class="underline underline-offset-4 text-(--color-model) hover:text-(--color-ink)"
          >tested once, under rules fixed in advance</.link>,
          on street and subway counts where nothing had been changed. The ranges held about as
          often as they claim. Sales, sign-ups and other kinds of data have not been tested to
          that standard.
        </.section_heading>
        <div class="report-prose text-(--color-ink-soft)">
          <p>It also depends on things no calculation can check:</p>
          <ul class="my-3 list-disc space-y-1 pl-5">
            <li>The change does not affect the comparison stores.</li>
            <li>Nothing else happens to the changed stores at the same time.</li>
            <li>
              The stores, the date and the number of weeks are chosen before anyone looks at the
              results.
            </li>
          </ul>
          <p>
            It needs at least 455 days of history, and at least three more comparison places than
            changed ones.
          </p>
        </div>
      </section>

      <section class="mx-auto mt-12 max-w-4xl">
        <div class="grid gap-4 md:grid-cols-2">
          <.cross_link
            navigate={~p"/demos/policy"}
            eyebrow="No places to compare with?"
            title="Did the policy change anything?"
          >
            When everything changes at once, all you have is the past of the same series.
          </.cross_link>
          <.cross_link
            navigate={~p"/trust/calibration"}
            eyebrow="Is a 95% range really 95%?"
            title="The planted truth, systematically"
          >
            Several planted effects, and every interval graded in public.
          </.cross_link>
        </div>
      </section>
    </Layouts.app>
    """
  end

  defp series_lines(%{chart: chart}, revealed) do
    observed = [
      %{points: chart.others, color: :ink, dash: true, width: 1.5, opacity: 0.6},
      %{points: chart.changed, color: :ink, width: 2.0}
    ]

    truth = %{
      points: chart.truth,
      x_offset: PlaceStudy.chart_weeks(),
      color: :truth,
      width: 2.0
    }

    if revealed, do: observed ++ [truth], else: observed
  end

  defp plan_items(plan) do
    for row <- plan do
      %{label: "#{row.weeks} weeks", value: percent(row.detectable_rise), color: :model}
    end
  end

  defp estimate_items(estimate, scenario, revealed) do
    estimated = %{
      label: "estimated",
      value: percent(estimate.effect),
      lower: percent(estimate.lower),
      upper: percent(estimate.upper),
      color: :lift
    }

    planted = %{label: "planted", value: scenario.effect * 1.0, color: :truth}

    if revealed, do: [estimated, planted], else: [estimated]
  end

  defp percent(fraction), do: Float.round(100.0 * fraction, 1)

  # The range is wholly on one side of zero.
  defp clear?(%{lower: lower, upper: upper}), do: lower > 0 or upper < 0

  @doc "The study's answer in one sentence: a size and a range, never a yes or no."
  def summary_line(%{effect: effect, lower: lower, upper: upper} = estimate) do
    cond do
      not clear?(estimate) ->
        "Honestly? Can't tell a rise from a fall. Anything from #{pct(lower)} to #{pct(upper)} is plausible."

      effect > 0 ->
        "Sales rose by about #{pct_plain(effect)}, plausibly #{pct_plain(lower)} to #{pct_plain(upper)}."

      true ->
        "Sales fell by about #{pct_plain(-effect)}, plausibly #{pct_plain(-upper)} to #{pct_plain(-lower)}."
    end
  end

  defp truth_line(%{effect: 0}) do
    "Planted: nothing. Any effect the study reports is noise."
  end

  defp truth_line(%{effect: effect}) do
    "Planted: #{signed(effect)}% at each changed store, from the day of the change."
  end

  @doc "How the estimate did against the planted effect, and whether the plan saw it coming."
  def grade_line(estimate, %{effect: effect}) do
    truth = effect / 100
    inside? = truth >= estimate.lower and truth <= estimate.upper

    small? =
      effect != 0 and truth < estimate.detectable_rise and truth > -estimate.detectable_fall

    range =
      if inside? do
        "The planted effect sits inside the 95% range."
      else
        "The planted effect fell outside the 95% range this time. That should happen about " <>
          "one time in twenty, and the study has no way of knowing when it does."
      end

    if small? do
      range <>
        " It is also smaller than the plan said this data could reliably detect, so a range that includes zero would be no surprise."
    else
      range
    end
  end
end
