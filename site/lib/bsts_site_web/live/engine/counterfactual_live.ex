defmodule BstsSiteWeb.Engine.CounterfactualLive do
  @moduledoc """
  Engine chapter: the counterfactual. One MCMC fit, all posterior draws kept,
  drawn as spaghetti: the spread IS the uncertainty. An alpha slider
  recomputes intervals from the stored draws without refitting.
  """
  use BstsSiteWeb, :live_view

  import BstsSite.Format

  alias BstsSite.Demos.Counterfactual, as: Demo
  alias BstsSiteWeb.AsyncDemo

  @default_effect 10

  @impl true
  def mount(_params, _session, socket) do
    effect = @default_effect

    {:ok,
     socket
     |> assign(page_title: "The counterfactual")
     |> assign(
       effect: effect,
       alpha: 0.05,
       scenario: Demo.scenario(effect),
       fit: nil,
       stats: nil,
       running: false,
       busy: false,
       error: false,
       revealed: false
     )
     |> AsyncDemo.open_with_default(:counterfactual_fit,
       key: :fit,
       work: &default_fit/0,
       apply_cached: fn socket, fit ->
         assign(socket, fit: fit, stats: Demo.stats(fit.result, socket.assigns.alpha))
       end
     )}
  end

  @doc "The default-parameter fit every visitor opens on (also primed at boot)."
  def default_fit, do: Demo.fit(@default_effect)

  @impl true
  def handle_event("adjust", %{"effect" => effect}, socket) do
    effect = Demo.clamp_effect(effect)

    {:noreply,
     assign(socket,
       effect: effect,
       scenario: Demo.scenario(effect),
       fit: nil,
       stats: nil,
       busy: false,
       error: false,
       revealed: false
     )}
  end

  def handle_event("run", _params, socket) do
    effect = socket.assigns.effect

    {:noreply, AsyncDemo.run_guarded(socket, :fit, fn -> Demo.fit(effect) end)}
  end

  def handle_event("adjust_alpha", %{"alpha" => alpha}, socket) do
    alpha = Demo.clamp_alpha(alpha)

    stats =
      case socket.assigns.fit do
        nil -> nil
        fit -> Demo.stats(fit.result, alpha)
      end

    {:noreply, assign(socket, alpha: alpha, stats: stats)}
  end

  def handle_event("reveal_truth", _params, socket) do
    {:noreply, assign(socket, revealed: true)}
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  @impl true
  def handle_async(:fit, outcome, socket) do
    {:noreply,
     AsyncDemo.handle_result(socket, outcome,
       page: __MODULE__,
       stale?: fn fit, socket -> fit.effect != socket.assigns.effect end,
       apply_result: fn socket, fit ->
         stats = Demo.stats(fit.result, socket.assigns.alpha)
         assign(socket, fit: fit, stats: stats)
       end
     )}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} track={:engine}>
      <div class="mx-auto max-w-4xl">
        <.mantra active={:compare} class="mb-4" />
        <.section_heading
          level={1}
          eyebrow="Engine · chapter 6"
          title="The world that didn't happen"
        >
          A causal effect is a comparison against a world we never observed. The model can't
          show us that world, but it can show us its honest guesses: fit on the pre-period
          only, then forward-simulate what should have happened, once per posterior draw.
          Below, {Demo.n_post()} days follow a planted step. Fit the model and every thin
          blue line is one complete answer to "what if we had done nothing?" The spread of
          the spaghetti is the uncertainty. No band is drawn because none is needed.
        </.section_heading>

        <form
          id="counterfactual-adjust-form"
          phx-change="adjust"
          class="mt-5 grid gap-x-10 gap-y-3 sm:grid-cols-2"
        >
          <.param_slider
            name="effect"
            label="Planted step at day 91"
            min={Demo.effect_range().first}
            max={Demo.effect_range().last}
            value={@effect}
            display={"+#{@effect} units/day"}
          />
          <div class="flex items-end">
            <button
              type="button"
              id="counterfactual-run"
              phx-click="run"
              disabled={@running}
              class="btn btn-sm btn-outline font-data text-xs"
            >
              {run_label(@running, @fit)}
            </button>
          </div>
        </form>

        <.figure no="1" caption={figure_caption(@fit)} execution={@fit && @fit.execution}>
          <:legend>
            <.swatch color={:ink} label="observed" />
            <.swatch :if={@fit} color={:model} label="counterfactual draws" />
            <.swatch :if={@fit} color={:model} label="posterior mean" dash />
            <.swatch :if={@fit && @revealed} color={:truth} label="planted no-step world" />
          </:legend>
          <.line_figure
            id="cf-spaghetti"
            title="Counterfactual trajectory draws"
            desc="Observed data is shown with posterior counterfactual trajectories and the posterior mean after fitting."
            height={320}
            y_label="units/day"
            series={
              spaghetti_series(@fit) ++
                [%{points: @scenario.observations, color: :ink, width: 1.5}] ++
                truth_baseline(@scenario, @fit && @revealed)
            }
            vlines={[%{x: Demo.pre_end(), label: "step planted"}]}
          />
        </.figure>

        <div :if={@busy} class="my-4">
          <.verdict_card
            role="status"
            aria-live="polite"
            verdict="Another visitor is sampling, try again in a moment."
            tone={:warning}
          >
            MCMC slots on this server are limited so everyone's demo stays responsive.
          </.verdict_card>
        </div>

        <.verdict_card
          :if={@error}
          class="my-4"
          role="alert"
          aria-live="polite"
          tone={:warning}
          verdict="This computation failed on our end and has been logged. Reload to try again."
        />

        <div :if={@fit} class="mt-8">
          <form phx-change="adjust_alpha" class="max-w-sm">
            <.param_slider
              name="alpha"
              label="Interval width (no refit)"
              min={Demo.alpha_min()}
              max={Demo.alpha_max()}
              step={0.05}
              value={@alpha}
              display={"#{@stats.coverage_pct}% interval (α = #{@alpha})"}
            />
          </form>
          <p class="report-prose mt-2 text-sm text-(--color-ink-soft)">
            Drag it: nothing refits. The {@fit.num_draws} draws are already stored, so a new
            interval is just new percentiles, recomputed in about a millisecond.
          </p>

          <.figure
            no="2"
            caption={"The #{@fit.num_draws} cumulative-effect draws, one per counterfactual trajectory. The dashed lines mark the #{@stats.coverage_pct}% interval. They move with the slider above."}
          >
            <:legend>
              <.swatch color={:model} label="posterior draws" />
              <.swatch :if={@revealed} color={:truth} label="planted truth" dash />
            </:legend>
            <.histogram
              id="cf-cumulative-hist"
              title="Cumulative-effect draw distribution"
              desc="Posterior cumulative-effect draws are shown with interval markers and planted truth when revealed."
              values={@fit.cumulative_draws}
              bins={18}
              vlines={hist_vlines(@stats, @scenario, @revealed)}
            />
          </.figure>

          <div class="grid gap-4 sm:grid-cols-[1fr_minmax(240px,0.8fr)]">
            <.verdict_card
              verdict={verdict_line(@stats)}
              tone={if @stats.significant?, do: :lift, else: :neutral}
            >
              <:stat
                label="Cumulative effect"
                value={"#{signed(@stats.cumulative.mean)} units"}
                hint={"#{@stats.coverage_pct}% CI [#{fmt(@stats.cumulative.lower)}, #{fmt(@stats.cumulative.upper)}]"}
              />
              <:stat label="Relative lift" value={pct(@stats.relative.mean)} />
              <:stat label="Posterior draws" value={"#{@fit.num_draws}"} />
            </.verdict_card>

            <.reveal_truth
              revealed={@revealed}
              truth={"Planted: a +#{@scenario.effect}/day step from day 91, #{signed(@scenario.truth.cumulative)} cumulative over #{@scenario.truth.post_days} days."}
              grade={grade_line(@stats, @scenario)}
            />
          </div>
        </div>

        <div :if={is_nil(@fit) and not @busy} class="my-4">
          <.verdict_card verdict="No verdict yet. The model hasn't looked." tone={:neutral}>
            Press "Fit the model" above. The sampler sees only days 1–{Demo.pre_end()}. The
            planted step stays hidden from it.
          </.verdict_card>
        </div>

        <.under_the_hood code={Demo.code_snippet()} />

        <div class="mt-8 grid gap-4 sm:grid-cols-3">
          <.cross_link
            navigate={~p"/demos/marketing"}
            eyebrow="Same engine, real question"
            title="Did the campaign work?"
          >
            The marketing demo asks this page's question with money on the line.
          </.cross_link>
          <.cross_link
            navigate={~p"/trust/calibration"}
            eyebrow="Grade the intervals"
            title="Are 95% intervals honest?"
          >
            Intervals are promises about the long run. The calibration page checks whether
            they're kept.
          </.cross_link>
          <.cross_link
            navigate={~p"/engine/gibbs"}
            eyebrow="Engine · chapter 4"
            title="Where the draws come from"
          >
            Each spaghetti strand starts as one Gibbs draw of states and variances.
          </.cross_link>
        </div>
      </div>
    </Layouts.app>
    """
  end

  defp run_label(true, _fit), do: "Sampling…"
  defp run_label(false, nil), do: "Fit the model (~1–2 s)"
  defp run_label(false, _fit), do: "Refit"

  # The world without the step, as we generated it. Drawn only after the
  # reveal, in the planted-truth color.
  defp truth_baseline(scenario, true) do
    [
      %{
        points: List.duplicate(scenario.truth.baseline, scenario.truth.post_days),
        x_offset: Demo.pre_end(),
        color: :truth,
        width: 2.0
      }
    ]
  end

  defp truth_baseline(_scenario, _not_revealed), do: []

  defp spaghetti_series(nil), do: []

  defp spaghetti_series(fit) do
    strands =
      Enum.with_index(fit.spaghetti)
      |> Enum.map(fn {draw, _i} ->
        %{
          points: draw,
          x_offset: Demo.pre_end(),
          color: :model,
          width: 1.0,
          opacity: 0.12
        }
      end)

    strands ++
      [
        %{
          points: fit.mean_counterfactual,
          x_offset: Demo.pre_end(),
          color: :model,
          dash: true,
          width: 2.0
        }
      ]
  end

  defp figure_caption(nil) do
    "120 days of observations, with a step planted at day 91. Fit the model to overlay its counterfactual draws."
  end

  defp figure_caption(fit) do
    "#{length(fit.spaghetti)} of the #{fit.num_draws} posterior counterfactual trajectories over days 91–120. " <>
      "Each thin line is one possible what-would-have-happened. The dashed line is their mean."
  end

  defp hist_vlines(stats, scenario, revealed) do
    interval = [
      %{x: stats.cumulative.lower, label: "lower", color: :model},
      %{x: stats.cumulative.upper, label: "upper", color: :model}
    ]

    if revealed do
      interval ++ [%{x: scenario.truth.cumulative, label: "truth", color: :truth}]
    else
      interval
    end
  end

  defp verdict_line(%{significant?: true} = stats) do
    "An effect shows: #{signed(stats.cumulative.mean)} units, and the #{stats.coverage_pct}% interval clears zero."
  end

  defp verdict_line(%{significant?: false} = stats) do
    "Honestly? Can't tell. The #{stats.coverage_pct}% interval straddles zero."
  end

  defp grade_line(stats, scenario) do
    truth = scenario.truth.cumulative
    %{lower: lo, upper: hi} = stats.cumulative

    cond do
      not is_number(lo) or not is_number(hi) ->
        nil

      truth >= lo and truth <= hi ->
        "The planted truth sits inside the #{stats.coverage_pct}% interval. Recovered."

      true ->
        "The planted truth fell outside the #{stats.coverage_pct}% interval. Narrow intervals miss more often. That's the trade the slider is making (see the calibration page)."
    end
  end
end
