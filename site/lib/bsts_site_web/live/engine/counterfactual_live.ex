defmodule BstsSiteWeb.Engine.CounterfactualLive do
  @moduledoc """
  How it works, step 6: the counterfactual. One MCMC fit, all posterior draws
  kept and drawn: their spread is the uncertainty. An alpha slider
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
     |> assign(page_title: "Predicting what would have happened")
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
          eyebrow="How it works, step 6"
          title="Predicting what would have happened"
        >
          A bakery sells about 50 loaves a day. On day 91 it starts delivering, and sales go up. How
          many would it have sold without delivery? Nobody can know for sure, because that month
          never happened. But BstsNx can look at the first {Demo.pre_end()} days and imagine {Demo.n_post()} ordinary days that could have followed. Then it does that again and
          again, a little differently each time.
        </.section_heading>

        <form
          id="counterfactual-adjust-form"
          phx-change="adjust"
          class="mt-5 grid gap-x-10 gap-y-3 sm:grid-cols-2"
        >
          <.param_slider
            name="effect"
            label="What delivery really does"
            min={Demo.effect_range().first}
            max={Demo.effect_range().last}
            value={@effect}
            display={if @effect == 0, do: "nothing at all", else: "+#{@effect} loaves a day"}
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
            <.swatch color={:ink} label="what happened" />
            <.swatch :if={@fit} color={:model} label="imagined months without delivery" />
            <.swatch :if={@fit} color={:model} label="their average" dash />
            <.swatch :if={@fit && @revealed} color={:truth} label="real answer without delivery" />
          </:legend>
          <.line_figure
            id="cf-spaghetti"
            title="Loaves sold per day, with and without delivery"
            desc="Daily sales for 120 days. From day 91, thin lines show imagined months without delivery and a dashed line shows their average."
            height={320}
            y_label="loaves sold per day"
            x_label="day"
            x_ticks={count_ticks(120, 10)}
            series={
              spaghetti_series(@fit) ++
                [%{points: @scenario.observations, color: :ink, width: 1.5}] ++
                truth_baseline(@scenario, @fit && @revealed)
            }
            vlines={[%{x: Demo.pre_end(), label: "delivery starts"}]}
          />
        </.figure>

        <div :if={@busy} class="my-4">
          <.verdict_card
            role="status"
            aria-live="polite"
            verdict="The server is busy with other visitors. Try again in a moment."
            tone={:warning}
          >
            We only run a few long calculations at a time, so the site stays quick for everyone.
          </.verdict_card>
        </div>

        <.verdict_card
          :if={@error}
          class="my-4"
          role="alert"
          aria-live="polite"
          tone={:warning}
          verdict="Something went wrong on our side. Reload the page to try again."
        />

        <div :if={@fit} class="mt-8">
          <.section_heading eyebrow="The answer" title="How many extra loaves?">
            Compare what really happened with each imagined month, and each one gives an answer.
            Most of the answers are close together. The likely range is where most of them land.
          </.section_heading>
          <form phx-change="adjust_alpha" class="max-w-sm">
            <.param_slider
              name="alpha"
              label="How many answers should the range cover?"
              min={Demo.alpha_min()}
              max={Demo.alpha_max()}
              step={0.05}
              value={@alpha}
              display={"#{@stats.coverage_pct}% of them"}
            />
          </form>
          <p class="report-prose mt-2 text-sm text-(--color-ink-soft)">
            A narrower range sounds more exact, but it is wrong more often. Most people use 95%.
          </p>

          <.figure
            no="2"
            caption={"The #{@fit.num_draws} answers, one from each imagined month. The two dashed lines mark the range that covers #{@stats.coverage_pct}% of them."}
          >
            <:legend>
              <.swatch color={:model} label="number of imagined months" />
              <.swatch :if={@revealed} color={:truth} label="real answer" dash />
            </:legend>
            <.histogram
              id="cf-cumulative-hist"
              title="Extra loaves, according to each imagined month"
              desc="A bar chart of how many imagined months gave each number of extra loaves, with the likely range marked and, once shown, the real answer."
              x_label={"extra loaves over #{Demo.n_post()} days"}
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
                label={"Extra loaves over #{Demo.n_post()} days"}
                value={signed(@stats.cumulative.mean)}
                hint={"#{@stats.coverage_pct}% range: #{signed(@stats.cumulative.lower)} to #{signed(@stats.cumulative.upper)}"}
              />
              <:stat label="Compared with no delivery" value={pct(@stats.relative.mean)} />
            </.verdict_card>

            <.reveal_truth
              revealed={@revealed}
              truth={truth_line(@scenario)}
              grade={grade_line(@stats, @scenario)}
            />
          </div>
        </div>

        <div :if={is_nil(@fit) and not @busy} class="my-4">
          <.verdict_card verdict="No answer yet." tone={:neutral}>
            Press "Imagine the month without delivery" above. BstsNx makes its prediction from days
            1 to {Demo.pre_end()} only. It doesn't peek at what happened next.
          </.verdict_card>
        </div>

        <.expert_terms>
          <:term name="Counterfactual">
            What would have happened without the change. Each thin line is one possible version.
          </:term>
          <:term name="Posterior predictive simulation">
            Imagining many months that would fit what was learned from the first {Demo.pre_end()} days.
          </:term>
          <:term name="Credible interval">
            The likely range.
          </:term>
          <:term name="Alpha">
            The share of answers left outside the range. It is {@alpha} now.
          </:term>
        </.expert_terms>

        <.under_the_hood code={Demo.code_snippet()} />

        <div class="mt-8 grid gap-4 sm:grid-cols-3">
          <.cross_link
            navigate={~p"/demos/marketing"}
            eyebrow="Example: an online shop"
            title="Did the ads bring in more orders?"
          >
            The same idea on a new question.
          </.cross_link>
          <.cross_link
            navigate={~p"/trust/calibration"}
            eyebrow="Can I trust it?"
            title="Five tests where we know the answer"
          >
            How often is the real answer inside the likely range?
          </.cross_link>
          <.cross_link
            navigate={~p"/engine/gibbs"}
            eyebrow="How it works, step 4"
            title="Working out how random the data is"
          >
            Each imagined month uses one of the guesses made there.
          </.cross_link>
        </div>
      </div>
    </Layouts.app>
    """
  end

  defp run_label(true, _fit), do: "Imagining…"
  defp run_label(false, nil), do: "Imagine the month without delivery"
  defp run_label(false, _fit), do: "Imagine it again"

  # Sales without delivery, as we made them up. Drawn only after the reveal,
  # in the real-answer color.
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
    "Loaves sold per day. Delivery starts on day 91. Press the button to add the imagined months without it."
  end

  defp figure_caption(fit) do
    "Loaves sold per day. The black line is what happened. Each thin blue line is one imagined month without delivery (#{length(fit.spaghetti)} of the #{fit.num_draws} are drawn). " <>
      "The dashed line is their average. Where the thin lines spread out, BstsNx is less sure."
  end

  defp hist_vlines(stats, scenario, revealed) do
    interval = [
      %{x: stats.cumulative.lower, label: "lower", color: :model},
      %{x: stats.cumulative.upper, label: "upper", color: :model}
    ]

    if revealed do
      interval ++ [%{x: scenario.truth.cumulative, label: "real answer", color: :truth}]
    else
      interval
    end
  end

  defp verdict_line(%{significant?: true} = stats) do
    "Yes, delivery probably made a difference: about #{signed(stats.cumulative.mean)} loaves."
  end

  defp verdict_line(%{significant?: false}) do
    "Can't tell. This could easily be luck."
  end

  defp truth_line(%{effect: 0}), do: "Delivery did nothing. Any difference you see is luck."

  defp truth_line(%{effect: effect, truth: truth}) do
    "Delivery added #{effect} loaves a day. Over #{truth.post_days} days, that is #{fmt(truth.cumulative)} loaves."
  end

  defp grade_line(stats, scenario) do
    truth = scenario.truth.cumulative
    %{lower: lo, upper: hi} = stats.cumulative

    cond do
      not is_number(lo) or not is_number(hi) ->
        nil

      truth >= lo and truth <= hi ->
        "BstsNx got it right: the real answer is inside the #{stats.coverage_pct}% range."

      true ->
        "BstsNx missed: the real answer is outside the #{stats.coverage_pct}% range. That should happen about #{100 - stats.coverage_pct} times in 100."
    end
  end
end
