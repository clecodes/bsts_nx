defmodule BstsSiteWeb.Engine.SmootherLive do
  @moduledoc """
  Engine chapter 3: the RTS smoother revisits the Kalman chapter's series
  with hindsight, and the Carter-Kohn simulation smoother draws whole
  alternative histories from the posterior.
  """
  use BstsSiteWeb, :live_view

  import BstsSite.Format

  alias BstsSite.Demos.Hindsight
  alias BstsSite.Demos.DefaultCache

  @impl true
  def mount(_params, _session, socket) do
    prepared = DefaultCache.get(:smoother, fn -> Hindsight.prepare() end)

    {:ok,
     socket
     |> assign(page_title: "Looking back makes it more accurate")
     |> assign(
       prepared: prepared,
       show_smoothed: false,
       draws: [],
       draw_count: 0,
       draw_exec: nil,
       revealed: false
     )}
  end

  @impl true
  def handle_event("toggle", params, socket) do
    {:noreply, assign(socket, show_smoothed: params["smoothed"] == "true")}
  end

  def handle_event("draw", _params, socket) do
    %{prepared: prepared, draws: draws, draw_count: count} = socket.assigns
    draw = Hindsight.draw(prepared, count)

    draws =
      (draws ++ [draw.points])
      |> Enum.take(-Hindsight.max_draws())

    {:noreply, assign(socket, draws: draws, draw_count: count + 1, draw_exec: draw.execution)}
  end

  def handle_event("reveal_truth", _params, socket) do
    {:noreply, assign(socket, revealed: true)}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} track={:engine}>
      <div class="mx-auto max-w-4xl">
        <.mantra active={:decompose} />
        <.section_heading
          level={1}
          class="mt-4"
          eyebrow="How it works, step 3"
          title="Looking back makes it more accurate"
        >
          This is the same greenhouse thermometer as in step 2. In that step, the guess for noon
          used only the readings up to noon. Now the day is over. If the readings at 12:15 and 12:30
          were much warmer, the greenhouse was probably already warming up at noon. So BstsNx goes
          back through the day and corrects each guess using what came later.
        </.section_heading>

        <div class="mt-5 flex flex-wrap items-center gap-x-6 gap-y-3">
          <form id="smoother-toggle-form" phx-change="toggle" class="flex items-center gap-2">
            <input type="hidden" name="smoothed" value="false" />
            <input
              type="checkbox"
              id="smoothed-toggle"
              name="smoothed"
              value="true"
              checked={@show_smoothed}
              class="toggle toggle-sm"
            />
            <label
              for="smoothed-toggle"
              class="font-data text-xs uppercase tracking-wider text-(--color-ink-soft)"
            >
              Show the corrected guesses
            </label>
          </form>

          <div class="flex items-center gap-3">
            <button
              type="button"
              id="smoother-draw"
              phx-click="draw"
              class="btn btn-sm btn-outline font-data text-xs"
            >
              Show another day that fits the readings
            </button>
            <span :if={@draw_count > 0} class="font-data text-xs text-(--color-ink-faint)">
              {min(@draw_count, Hindsight.max_draws())} shown
            </span>
            <.exec_badge :if={@draw_exec} execution={@draw_exec} />
          </div>
        </div>

        <.figure
          no="1"
          caption={figure_caption(@show_smoothed, @draws, @revealed)}
          execution={@prepared.execution}
        >
          <:legend>
            <.swatch color={:ink} label="thermometer readings" />
            <.swatch color={:model} label="guess at the time" dash />
            <.swatch :if={@show_smoothed} color={:model} label="corrected guess" />
            <.swatch :if={@draws != []} color={:model} label="days that fit the readings" />
            <.swatch :if={@revealed} color={:truth} label="real temperature" />
          </:legend>
          <.line_figure
            id="smoother-chart"
            title="Greenhouse temperature, guessed at the time and corrected later"
            desc="Thermometer readings with the guess made at the time and, when turned on, the corrected guess, other days that fit the readings, and the real temperature."
            height={340}
            y_label="temperature in °C"
            x_ticks={[{0, "midnight"}, {24, "6 am"}, {48, "noon"}, {72, "6 pm"}]}
            series={chart_series(@prepared, @draws, @show_smoothed, @revealed)}
          />
        </.figure>

        <div class="grid gap-4 sm:grid-cols-[1fr_minmax(240px,0.8fr)]">
          <.verdict_card
            verdict={"Looking back makes BstsNx #{fmt1(sd_cut_pct(@prepared))}% less unsure."}
            tone={:neutral}
          >
            It uses the same readings and the same method. The only difference is that it also uses
            what came later.
            <:stat
              label="How unsure at the time"
              value={"about ±#{fmt2(@prepared.avg_sd_filt)} °C"}
            />
            <:stat
              label="How unsure after looking back"
              value={"about ±#{fmt2(@prepared.avg_sd_smooth)} °C"}
            />
          </.verdict_card>

          <.reveal_truth
            revealed={@revealed}
            truth="The green line on the chart is the real temperature in the greenhouse."
            grade={grade_line(@prepared)}
          />
        </div>

        <p class="report-prose mt-6 text-sm text-(--color-ink-soft)">
          Now press "Show another day that fits the readings" a few times. We will never know the
          real temperature exactly, because many slightly different days could have given these
          same readings. Each thin line is one of them. Where the lines bunch together, BstsNx is
          sure. Where they spread out, it isn't.
        </p>

        <.expert_terms>
          <:term name="Filtering">Guessing using only the past.</:term>
          <:term name="Smoothing">
            Going back and correcting the guesses once you have all the data. This method is called
            the Rauch-Tung-Striebel (RTS) smoother.
          </:term>
          <:term name="Latent state">
            The real value you can't see directly. Here, the real temperature.
          </:term>
          <:term name="Posterior draw">One day that fits the readings.</:term>
        </.expert_terms>

        <.under_the_hood code={Hindsight.code_snippet()} />

        <div class="mt-8 grid gap-4 md:grid-cols-2">
          <.cross_link
            navigate={~p"/engine/kalman"}
            eyebrow="Back: step 2"
            title="Finding the real value behind shaky measurements"
          >
            How the guesses at the time were made.
          </.cross_link>
          <.cross_link
            navigate={~p"/engine/gibbs"}
            eyebrow="Next: step 4"
            title="Working out how random the data is"
          >
            So far we told BstsNx how shaky the thermometer is. What if you don't know?
          </.cross_link>
        </div>
      </div>
    </Layouts.app>
    """
  end

  defp chart_series(prepared, draws, show_smoothed, revealed) do
    observed = [%{points: prepared.observations, color: :ink, width: 1.2, opacity: 0.5}]

    spaghetti =
      Enum.map(draws, fn points ->
        %{points: points, color: :model, width: 1.0, opacity: 0.2}
      end)

    filtered = [%{points: prepared.filt_means, color: :model, dash: true, width: 1.6}]

    smoothed =
      if show_smoothed do
        [%{points: prepared.smooth_means, color: :model, width: 2.2}]
      else
        []
      end

    truth =
      if revealed do
        [%{points: prepared.latent, color: :truth, width: 2.0}]
      else
        []
      end

    observed ++ spaghetti ++ filtered ++ smoothed ++ truth
  end

  defp figure_caption(show_smoothed, draws, revealed) do
    smoothed_part =
      if show_smoothed,
        do: " The solid line is the corrected guess.",
        else: " Turn on the corrected guesses above to compare."

    draws_part =
      case length(draws) do
        0 -> ""
        1 -> " The thin line is another day that would fit the readings."
        n -> " The #{n} thin lines are other days that would fit the readings."
      end

    truth_part = if revealed, do: " The green line is the real temperature.", else: ""

    "Greenhouse temperature over one day. The dashed line is the guess BstsNx made at the time." <>
      smoothed_part <> draws_part <> truth_part
  end

  defp sd_cut_pct(prepared) do
    (1.0 - prepared.avg_sd_smooth / prepared.avg_sd_filt) * 100.0
  end

  defp grade_line(prepared) do
    cut = (1.0 - prepared.rmse_smooth / prepared.rmse_filt) * 100.0

    "The guesses made at the time were usually off by about #{fmt2(prepared.rmse_filt)} °C. The corrected ones were off by about #{fmt2(prepared.rmse_smooth)} °C, which is #{fmt1(cut)}% better."
  end
end
