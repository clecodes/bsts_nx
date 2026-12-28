defmodule BstsSiteWeb.Trust.CalibrationLive do
  @moduledoc """
  Five tests where we know the answer. Five copies of one series, five hidden
  effects (one of them zero), five MCMC fits. Then the real answers come out
  and every range is checked.
  """
  use BstsSiteWeb, :live_view

  import BstsSite.Format

  alias BstsSite.Demos.Calibration
  alias BstsSiteWeb.AsyncDemo

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(page_title: "Five tests where we know the answer")
     |> assign(
       series: Calibration.series(),
       sweep: nil,
       running: false,
       busy: false,
       error: false
     )
     |> assign(revealed: false)
     |> AsyncDemo.open_with_default(:calibration_sweep,
       key: :sweep,
       work: &default_fit/0,
       apply_cached: fn socket, sweep -> assign(socket, sweep: sweep) end
     )}
  end

  @doc "The default sweep every visitor opens on (also primed at boot)."
  def default_fit, do: Calibration.run_sweep(Calibration.series())

  @impl true
  def handle_event("run_sweep", _params, socket) do
    series = socket.assigns.series

    {:noreply, AsyncDemo.run_guarded(socket, :sweep, fn -> Calibration.run_sweep(series) end)}
  end

  def handle_event("reveal_truth", _params, socket) do
    {:noreply, assign(socket, revealed: true)}
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  @impl true
  def handle_async(:sweep, outcome, socket) do
    {:noreply,
     AsyncDemo.handle_result(socket, outcome,
       page: __MODULE__,
       apply_result: fn socket, sweep -> assign(socket, sweep: sweep) end
     )}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} track={:trust}>
      <div class="mx-auto max-w-4xl">
        <.mantra active={:compare} class="mb-4" />
        <.section_heading
          level={1}
          eyebrow="Can I trust it?"
          title="Five tests where we know the answer"
        >
          Getting one answer right could be luck, so here are five tests. Each is a made-up café
          that sells about 100 cakes a day. On day 71 each café changes its menu. The new menu sells
          a different number of extra cakes in each one, and in one café it does nothing at all.
          BstsNx isn't told any of this. It has to work out every answer from the sales.
        </.section_heading>

        <.figure
          no="1"
          caption={"Cakes sold per day in all five cafés, drawn on top of each other. Before day 71 they are exactly the same. Even the best menu adds only #{fmt(@series.max_per_step)} cakes a day, while sales go up and down by about #{fmt1(@series.noise_sd)} for no reason. That makes the test hard."}
        >
          <:legend>
            <.swatch color={:ink} label="cakes sold (5 cafés)" />
            <.swatch :if={@revealed} color={:truth} label="real average in each café" dash />
          </:legend>
          <.line_figure
            id="calibration-data"
            title="Cakes sold per day in five cafés"
            desc="Five lines of daily cake sales that are the same until day 71 and then differ slightly. The real averages are added once shown."
            height={280}
            y_label="cakes sold per day"
            x_label="day"
            x_ticks={count_ticks(90, 10)}
            series={data_series(@series, @revealed)}
            vlines={[%{x: Calibration.pre_end(), label: "new menu"}]}
          />
        </.figure>

        <div class="flex flex-wrap items-center gap-4">
          <button
            type="button"
            phx-click="run_sweep"
            disabled={@running}
            class="btn btn-primary font-data"
          >
            {if @sweep, do: "Run the five tests again", else: "Run the five tests"}
          </button>
          <p
            :if={@running}
            role="status"
            aria-live="polite"
            aria-busy="true"
            class="font-data text-sm text-(--color-ink-soft)"
          >
            Working on the five cafés, one after another…
          </p>
        </div>

        <.verdict_card
          :if={@busy}
          class="mt-6"
          role="status"
          aria-live="polite"
          verdict="The server is busy with other visitors. Try again in a moment."
          tone={:warning}
        >
          We only run a few long calculations at a time, so the site stays quick for everyone.
        </.verdict_card>

        <.verdict_card
          :if={@error}
          class="mt-6"
          role="alert"
          aria-live="polite"
          tone={:warning}
          verdict="Something went wrong on our side. Reload the page to try again."
        />

        <div :if={@sweep} class="mt-2">
          <.figure
            no="2"
            caption="How many extra cakes BstsNx thinks the new menu sold in each café over 20 days. The thin black line is the likely range."
            execution={@sweep.execution}
          >
            <:legend>
              <.swatch color={:lift} label="extra cakes (estimate)" />
              <.swatch :if={@revealed} color={:truth} label="real answer" />
            </:legend>
            <.bar_figure
              id="calibration-sweep"
              title="Extra cakes sold in each café"
              desc="One bar for each café with its estimated extra cakes and likely range, and the real answer once shown."
              items={sweep_items(@sweep, @revealed)}
              height={if @revealed, do: 400, else: 230}
            />
          </.figure>

          <div class="grid gap-4 sm:grid-cols-[1fr_minmax(240px,0.9fr)]">
            <.verdict_card
              verdict={verdict_line(@sweep, @revealed)}
              tone={verdict_tone(@sweep, @revealed)}
            >
              <p :if={!@revealed}>
                These are BstsNx's five answers. In which café do you think the menu did nothing?
              </p>
              <:stat
                :for={{c, i} <- Enum.with_index(@sweep.cases)}
                label={"Café #{case_label(i)}"}
                value={signed(c.mean)}
                hint={"likely between #{signed(c.lower)} and #{signed(c.upper)}"}
              />
            </.verdict_card>

            <.reveal_truth
              revealed={@revealed}
              truth="Extra cakes over 20 days: café A 0, B 5, C 10, D 20, E 40."
              grade={grade_line(@sweep)}
            />
          </div>

          <.section_heading
            class="mt-12"
            eyebrow="A bit more detail"
            title="What does a likely range promise?"
          >
            It promises to contain the real answer about 19 times out of 20. So about 1 miss in 20
            is what you should expect. If it never missed, the ranges would be wider than they need
            to be. Five tests are too few to prove the promise, because five out of five can happen
            by chance. They are a quick check that you can see for yourself.
          </.section_heading>

          <.expert_terms>
            <:term name="Calibration">Checking that ranges are right as often as they claim.</:term>
            <:term name="Coverage">How often the real answer is inside the range.</:term>
            <:term name="Placebo">A test where nothing really happened, like café A.</:term>
            <:term name="Known-lift injection">
              Adding an effect you chose to the data, then checking whether the method finds it.
              Programmers can run many more of these tests with <code>BstsNx.Validation.known_lift_injection/3</code>.
            </:term>
          </.expert_terms>
        </div>

        <.under_the_hood code={Calibration.code_snippet()} />

        <div class="mt-10 grid gap-4 md:grid-cols-3">
          <.cross_link
            navigate={~p"/engine/gibbs"}
            eyebrow="How it works, step 1"
            title="Can you tell a real change from luck?"
          >
            Try a harder version of this test yourself, by eye.
          </.cross_link>
          <.cross_link
            navigate={~p"/trust/diagnostics"}
            eyebrow="With your own data"
            title="Five ways to catch a bad result"
          >
            What to check when nobody knows the real answer.
          </.cross_link>
          <.cross_link
            navigate={~p"/speed"}
            eyebrow="Speed"
            title="The quick way and the thorough way"
          >
            This page uses the thorough way, five times over.
          </.cross_link>
        </div>
      </div>
    </Layouts.app>
    """
  end

  # ── figure helpers ──────────────────────────────────────────────────

  defp data_series(series, revealed) do
    pre_end = Calibration.pre_end()
    pre = %{points: Enum.take(series.base, pre_end), color: :ink, width: 1.5}

    posts =
      series.cases
      |> Enum.with_index()
      |> Enum.map(fn {c, i} ->
        %{
          points: Enum.slice(c.observations, (pre_end - 1)..-1//1),
          x_offset: pre_end - 1,
          color: :ink,
          width: 1.2,
          opacity: 0.3 + 0.175 * i
        }
      end)

    truths =
      if revealed do
        Enum.map(series.cases, fn c ->
          %{
            points: List.duplicate(c.truth_mean, Calibration.n_post()),
            x_offset: pre_end,
            color: :truth,
            width: 1.3,
            dash: true
          }
        end)
      else
        []
      end

    [pre | posts] ++ truths
  end

  defp sweep_items(sweep, false) do
    sweep.cases
    |> Enum.with_index()
    |> Enum.map(fn {c, i} ->
      %{
        label: "Café #{case_label(i)}",
        value: c.mean,
        lower: c.lower,
        upper: c.upper,
        color: :lift
      }
    end)
  end

  defp sweep_items(sweep, true) do
    sweep.cases
    |> Enum.with_index()
    |> Enum.flat_map(fn {c, i} ->
      [
        %{
          label: "Café #{case_label(i)}, estimate",
          value: c.mean,
          lower: c.lower,
          upper: c.upper,
          color: :lift
        },
        %{label: "Café #{case_label(i)}, real answer", value: c.truth, color: :truth}
      ]
    end)
  end

  defp case_label(i), do: Enum.at(~w(A B C D E), i)

  # ── verdict helpers ─────────────────────────────────────────────────

  defp verdict_line(_sweep, false), do: "Five answers. How many are right?"

  defp verdict_line(sweep, true) do
    "The real answer is inside the likely range in #{sweep.covered_count} of 5 cafés."
  end

  defp verdict_tone(_sweep, false), do: :neutral
  defp verdict_tone(%{covered_count: 5}, true), do: :truth
  defp verdict_tone(_sweep, true), do: :warning

  defp grade_line(sweep) do
    nothing_happened =
      if sweep.placebo_straddles? do
        "In café A, where the menu did nothing, it correctly said it couldn't find an effect."
      else
        "In café A, where the menu did nothing, it claimed an effect. That is a false alarm."
      end

    nothing_happened <> " " <> cant_tell_line(sweep.cases)
  end

  # A range that holds the real answer can still be too wide to show an effect.
  defp cant_tell_line(cases) do
    changed = Enum.reject(cases, &(&1.truth == 0.0))
    unclear = Enum.count(changed, &(&1.lower <= 0.0 and &1.upper >= 0.0))

    if unclear == 0 do
      "In the other #{length(changed)}, it could tell the menu made a difference."
    else
      "In #{unclear} of the other #{length(changed)}, the menu did sell more, but the range includes zero, so BstsNx " <>
        "had to say \"can't tell\". Effects this small are hard to see in sales that jump around this much."
    end
  end
end
