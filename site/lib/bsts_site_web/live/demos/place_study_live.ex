defmodule BstsSiteWeb.Demos.PlaceStudyLive do
  @moduledoc """
  /demos/places: "Did the new store layout sell more?"

  A chain changes the layout at a few of its stores. `BstsNx.PlaceStudy` says
  beforehand how small an effect the data could show, and afterwards how large
  the effect probably was. It gives an estimate and a range, never a yes or no.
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
     |> assign(page_title: "Did the new store layout sell more?")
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
          eyebrow="Example: a chain of 12 stores"
          title="Did the new store layout sell more?"
        >
          On Monday 6 July 2026, a few of the chain's {PlaceStudy.stores()} stores open with a new
          layout. The other stores stay as they were. All of them live through the same weather,
          holidays and slow weeks, so the unchanged stores show what would probably have happened
          anyway. We made up the sales, so you decide what the new layout really does.
        </.section_heading>

        <form id="places-controls" phx-change="adjust" class="grid gap-x-10 gap-y-3 sm:grid-cols-3">
          <.param_slider
            name="effect"
            label="What the layout really does"
            min={PlaceStudy.effect_range().first}
            max={PlaceStudy.effect_range().last}
            value={@scenario.effect}
            display={"#{signed(@scenario.effect)}% sales"}
          />
          <.param_slider
            name="changed"
            label="Stores with the new layout"
            min={PlaceStudy.changed_range().first}
            max={PlaceStudy.changed_range().last}
            value={@scenario.changed_count}
            display={"#{@scenario.changed_count} of #{PlaceStudy.stores()}"}
          />
          <.param_slider
            name="noise"
            label="Random ups and downs"
            min={PlaceStudy.noise_range().first}
            max={PlaceStudy.noise_range().last}
            value={@scenario.noise}
            display={"about ±#{@scenario.noise}% a day"}
          />
        </form>

        <.figure
          no="1"
          caption={"Weekly sales, averaged over each group of stores. 100 means a store's usual week, taken from the #{PlaceStudy.chart_weeks()} weeks before the new layout. So 110 is 10% above usual."}
        >
          <:legend>
            <.swatch color={:ink} label="stores with the new layout" />
            <.swatch color={:ink} label="other stores" dash />
            <.swatch
              :if={@revealed}
              color={:truth}
              label="real answer without the layout"
            />
          </:legend>
          <.line_figure
            id="places-series"
            title="Weekly sales at stores with and without the new layout"
            desc="Two lines of weekly sales, one for the stores with the new layout and one for the others, before and after the layout changed."
            height={300}
            y_label="weekly sales (usual week = 100)"
            x_label="week"
            x_ticks={count_ticks(PlaceStudy.chart_weeks() + PlaceStudy.weeks(), 5)}
            series={series_lines(@scenario, @revealed)}
            vlines={[%{x: PlaceStudy.chart_weeks(), label: "new layout"}]}
          />
        </.figure>
        <p class="report-prose text-sm text-(--color-ink-soft)">
          The dashed line is a plain average, to make the chart easy to read. BstsNx does something
          more careful. Some stores move together more than others, so it works out how much each
          unchanged store should count, using the half year before the new layout.
        </p>
      </section>

      <section class="mx-auto mt-12 max-w-4xl">
        <.section_heading eyebrow="The answer" title="Check first, then measure">
          Before the change, BstsNx asks how big an effect would have to be for this data to show
          it. It pretends the new layout arrived in each
          earlier week, when nothing did, and sees how far off it would have been.
          Those misses show how wrong it usually is. After the change, it measures the {PlaceStudy.weeks()} weeks with the new layout, and uses the same misses to say how sure
          it is.
        </.section_heading>

        <div class="flex flex-wrap items-center gap-3">
          <button
            :if={!@running}
            type="button"
            id="places-run"
            phx-click="run_study"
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
            Working it out. This takes a few seconds…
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

        <div :if={@study}>
          <h3 class="font-display mt-8 text-xl font-bold">
            Before: how big would the effect have to be?
          </h3>
          <.figure
            no="2"
            caption="The smallest rise in sales that BstsNx would notice about 8 times out of 10, if you waited 2, 4 or 8 weeks. This uses only sales from before the new layout."
            execution={@study.plan_execution}
          >
            <:legend>
              <.swatch color={:model} label="smallest rise it would usually notice" />
            </:legend>
            <.bar_figure
              id="places-plan"
              title="Smallest rise it would usually notice, by number of weeks"
              desc="One bar each for waiting 2, 4 and 8 weeks. A shorter bar means a smaller effect can be noticed."
              items={plan_items(@study.plan)}
              unit="%"
              height={150}
            />
          </.figure>
          <p class="report-prose text-sm text-(--color-ink-soft)">
            This is worth knowing before you spend money on new layouts. If you expect sales to
            rise 5% and the data can only show 15%, you would learn nothing. Try changing more
            stores, or turning down the random ups and downs. Waiting longer doesn't always help,
            because stores slowly drift apart for their own reasons.
          </p>

          <h3 class="font-display mt-8 text-xl font-bold">
            After {PlaceStudy.weeks()} weeks: how big was the effect?
          </h3>
          <.figure
            no="3"
            caption="How much the new layout changed sales. The bar is the best estimate. The thin black line is the likely range, built to contain the real answer about 19 times out of 20."
            execution={@study.estimate_execution}
          >
            <:legend>
              <.swatch color={:lift} label="estimate" />
              <.swatch :if={@revealed} color={:truth} label="real answer" />
            </:legend>
            <.bar_figure
              id="places-estimate"
              title="Change in sales from the new layout"
              desc="The estimated percentage change in sales with its likely range, and the real answer once shown."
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
                label="Change in sales"
                value={pct(@study.estimate.effect)}
                hint={"likely between #{pct(@study.estimate.lower)} and #{pct(@study.estimate.upper)}"}
              />
              <:stat
                label="Smallest change it would usually notice"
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
          You can see the real answer once BstsNx has given its own.
        </p>
      </section>

      <section class="mx-auto mt-12 max-w-4xl">
        <.section_heading eyebrow="A bit more detail" title="Does this work on real data?">
          The sales above are made up. We also <.link
            href={@results_url}
            class="underline underline-offset-4 text-(--color-model) hover:text-(--color-ink)"
          >tested the method once on real data</.link>, with the rules fixed before we looked. We
          used street and subway counts from places where nothing had changed, so the right answer
          was zero. The likely ranges were right about as often as they claim to be. We have not
          tested sales, sign-ups or other kinds of numbers that carefully.
        </.section_heading>
        <div class="report-prose text-(--color-ink-soft)">
          <p>The answer is only as good as these three things, which no calculation can check:</p>
          <ul class="my-3 list-disc space-y-1 pl-5">
            <li>
              The new layout doesn't affect the other stores, for example by pulling customers away
              from them.
            </li>
            <li>Nothing else happens to the changed stores at the same time.</li>
            <li>
              You pick the stores, the date and the number of weeks before anyone looks at the
              results.
            </li>
          </ul>
          <p>
            It needs at least 455 days of past data, and at least three more unchanged places than
            changed ones.
          </p>
        </div>

        <.expert_terms>
          <:term name="Treated and control groups">
            The stores with the new layout, and the stores without it.
          </:term>
          <:term name="Synthetic control">
            Mixing the unchanged stores, each with its own weight, into a stand-in for the changed
            ones.
          </:term>
          <:term name="Minimum detectable effect (at 80% power)">
            The smallest effect the data would show about 8 times out of 10.
          </:term>
          <:term name="Placebo test">
            Pretending a change happened when nothing did, to see how wrong the method usually is.
          </:term>
          <:term name="95% interval">The likely range.</:term>
        </.expert_terms>

        <.under_the_hood code={PlaceStudy.code_snippet()} />
      </section>

      <section class="mx-auto mt-12 max-w-4xl">
        <div class="grid gap-4 md:grid-cols-2">
          <.cross_link
            navigate={~p"/check"}
            eyebrow="Your own numbers"
            title="Could your data show it?"
          >
            Upload daily numbers from your places and see how big an effect would have to be.
          </.cross_link>
          <.cross_link
            navigate={~p"/demos/policy"}
            eyebrow="Nothing to compare with?"
            title="Did the lower speed limit prevent crashes?"
          >
            When the change happens everywhere at once, all you have to go on is the past.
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

    real = %{label: "real answer", value: scenario.effect * 1.0, color: :truth}

    if revealed, do: [estimated, real], else: [estimated]
  end

  defp percent(fraction), do: Float.round(100.0 * fraction, 1)

  # The range is wholly on one side of zero.
  defp clear?(%{lower: lower, upper: upper}), do: lower > 0 or upper < 0

  @doc "The study's answer in one sentence: a size and a range, never a yes or no."
  def summary_line(%{effect: effect, lower: lower, upper: upper} = estimate) do
    cond do
      not clear?(estimate) ->
        "Can't tell. Sales may have risen or fallen: anything from #{pct(lower)} to #{pct(upper)} is likely."

      effect > 0 ->
        "Sales rose by about #{pct_plain(effect)}, and likely by between #{pct_plain(lower)} and #{pct_plain(upper)}."

      true ->
        "Sales fell by about #{pct_plain(-effect)}, and likely by between #{pct_plain(-upper)} and #{pct_plain(-lower)}."
    end
  end

  defp truth_line(%{effect: 0}) do
    "The new layout did nothing. Any difference you see is luck."
  end

  defp truth_line(%{effect: effect}) do
    "The new layout changed sales by #{signed(effect)}% at each store that got it, from the first day."
  end

  @doc "How the estimate did against the real answer, and whether the effect was big enough to notice."
  def grade_line(estimate, %{effect: effect}) do
    truth = effect / 100
    inside? = truth >= estimate.lower and truth <= estimate.upper

    small? =
      effect != 0 and truth < estimate.detectable_rise and truth > -estimate.detectable_fall

    range =
      if inside? do
        "BstsNx got it right: the real answer is inside its likely range."
      else
        "BstsNx missed this time: the real answer is outside its likely range. That should happen " <>
          "about 1 time in 20, and it has no way of knowing when it does."
      end

    if small? do
      range <>
        " The real effect is also smaller than this data can usually show, so \"can't tell\" would be no surprise."
    else
      range
    end
  end
end
