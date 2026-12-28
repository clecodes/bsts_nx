defmodule BstsSiteWeb.Trust.DiagnosticsLive do
  @moduledoc """
  Trust: break your own results. One causal-impact fit on planted data, then
  the `BstsNx.Validation` suite tries to knock it over five different ways.
  """
  use BstsSiteWeb, :live_view

  import BstsSite.Format

  alias BstsSite.Demos.Diagnostics
  alias BstsSiteWeb.AsyncDemo

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(page_title: "Five ways to catch a bad result")
     |> assign(
       scenario: Diagnostics.scenario(),
       result: nil,
       running: false,
       busy: false,
       error: false
     )
     |> assign(revealed: false)
     |> AsyncDemo.open_with_default(:diagnostics_result,
       key: :checks,
       work: &default_fit/0,
       apply_cached: fn socket, result -> assign(socket, result: result) end
     )}
  end

  @doc "The default fit and checks every visitor opens on (also primed at boot)."
  def default_fit, do: Diagnostics.run(Diagnostics.scenario())

  @impl true
  def handle_event("run_checks", _params, socket) do
    scenario = socket.assigns.scenario

    {:noreply, AsyncDemo.run_guarded(socket, :checks, fn -> Diagnostics.run(scenario) end)}
  end

  def handle_event("reveal_truth", _params, socket) do
    {:noreply, assign(socket, revealed: true)}
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  @impl true
  def handle_async(:checks, outcome, socket) do
    {:noreply,
     AsyncDemo.handle_result(socket, outcome,
       page: __MODULE__,
       apply_result: fn socket, result -> assign(socket, result: result) end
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
          title="Five ways to catch a bad result"
        >
          With real data, nobody can tell you the right answer. But you can still catch many wrong
          ones. BstsNx has five checks for that, and here they are on one example. A small museum
          gets about 100 visitors a day. On day {Diagnostics.post_start()} it puts up posters around
          town. BstsNx estimates how many visitors the posters brought in over the next {Diagnostics.n_post()} days, and then we try to prove it wrong.
        </.section_heading>

        <.figure
          no="1"
          caption={fig1_caption(@result)}
          execution={@result && @result.execution_fit}
        >
          <:legend>
            <.swatch color={:ink} label="what happened" />
            <.swatch :if={@result} color={:model} label="prediction without posters" dash />
          </:legend>
          <.line_figure
            id="diagnostics-fit"
            title="Museum visitors per day"
            desc="Daily visitors for 130 days, with the prediction without posters and its likely range over the 30 days being measured."
            height={300}
            y_label="visitors per day"
            x_label="day"
            x_ticks={count_ticks(130, 10)}
            series={fit_series(@scenario, @result)}
            bands={fit_bands(@result)}
            vlines={[
              %{x: Diagnostics.post_start() - 1, label: "posters go up"},
              %{x: Diagnostics.post_end(), label: "end of measuring"}
            ]}
          />
        </.figure>

        <div class="flex flex-wrap items-center gap-4">
          <button
            type="button"
            phx-click="run_checks"
            disabled={@running}
            class="btn btn-primary font-data"
          >
            {if @result, do: "Run the five checks again", else: "Run the five checks"}
          </button>
          <p
            :if={@running}
            role="status"
            aria-live="polite"
            aria-busy="true"
            class="font-data text-sm text-(--color-ink-soft)"
          >
            Working out the answer, then checking it five ways…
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

        <div :if={@result} class="mt-2">
          <div class="grid gap-4 sm:grid-cols-[1fr_minmax(240px,0.9fr)]">
            <.verdict_card
              verdict={effect_verdict(@result)}
              tone={if @result.significant?, do: :lift, else: :neutral}
            >
              <:stat
                label={"Extra visitors over #{Diagnostics.n_post()} days"}
                value={signed(@result.cumulative.mean)}
                hint={"likely between #{signed(@result.cumulative.lower)} and #{signed(@result.cumulative.upper)}"}
              />
              <:stat label="Compared with no posters" value={pct(@result.relative.mean)} />
              <:stat label="Checks passed" value={"#{@result.pass_count} of 5"} />
            </.verdict_card>

            <.reveal_truth
              revealed={@revealed}
              truth={"The posters brought in #{fmt(@scenario.truth.per_step)} extra visitors a day from day #{Diagnostics.post_start()}. Over #{@scenario.truth.window_days} days, that is #{fmt(@scenario.truth.cumulative)}."}
              grade={grade_line(@result, @scenario)}
            />
          </div>

          <.figure
            no="2"
            caption={"How far off BstsNx was on each day before the posters. If its ranges are fair, about 95% of the days should be inside the shaded band. Here #{cov_pct(@result)}% of the #{Diagnostics.n_pre()} days are."}
            execution={@result.execution_checks}
          >
            <:legend>
              <.swatch color={:ink} label="how far off it was" />
              <.swatch color={:model} label="where 95% of days should be" />
            </:legend>
            <.line_figure
              id="diagnostics-residuals"
              title="How far off BstsNx was on each day before the posters"
              desc="A line around zero showing the miss on each day, with a band where about 95% of the days should fall."
              height={220}
              y_label="visitors above or below what BstsNx expected"
              x_label="day"
              x_ticks={count_ticks(Diagnostics.n_pre(), 10)}
              series={[%{points: @result.residuals, color: :ink, width: 1.3}]}
              bands={[
                %{lower: @result.resid_lower, upper: @result.resid_upper, x_offset: 0}
              ]}
              hlines={[%{y: 0.0, label: nil, color: :ink}]}
            />
          </.figure>

          <h3 class="font-display mt-8 text-xl font-bold">The five checks</h3>
          <div class="mt-4 grid gap-4 sm:grid-cols-2 lg:grid-cols-3">
            <.verdict_card
              verdict={
                check_verdict(@result.verdicts.prediction_error, "is it close on normal days?")
              }
              tone={check_tone(@result.verdicts.prediction_error)}
            >
              Before the posters, its numbers should be close to the real ones. If it can't even
              describe normal days, its prediction is worth nothing.
              <:stat
                label="Usual miss"
                value={pct_plain(@result.details.prediction_error.mape)}
                hint="of the day's visitors"
              />
            </.verdict_card>

            <.verdict_card
              verdict={check_verdict(@result.verdicts.coverage, "are its ranges fair?")}
              tone={check_tone(@result.verdicts.coverage)}
            >
              About 95% of normal days should fall inside the range. Far fewer means it is too sure
              of itself. All of them means the range is too wide to be useful. Anything from 85% to
              99% passes.
              <:stat
                label="Days inside the range"
                value={"#{cov_pct(@result)}%"}
                hint={"#{@result.details.coverage.n_covered} of #{@result.details.coverage.n_total}"}
              />
            </.verdict_card>

            <.verdict_card
              verdict={check_verdict(@result.verdicts.durbin_watson, "did it miss a pattern?")}
              tone={check_tone(@result.verdicts.durbin_watson)}
            >
              Its misses should look random. If it is too low for several days in a row, then too
              high for several, there is a pattern it hasn't learned. A score of 2 means random, and
              1.5 to 2.5 passes.
              <:stat label="Score" value={fmt2(@result.details.durbin_watson.statistic)} />
            </.verdict_card>

            <.verdict_card
              verdict={
                check_verdict(@result.verdicts.placebo, "does it see things that aren't there?")
              }
              tone={check_tone(@result.verdicts.placebo)}
            >
              We pretend the posters went up at a time when nothing happened: days {elem(
                @result.details.placebo_window,
                0
              ) + 1} to {elem(
                @result.details.placebo_window,
                1
              ) + 1}. It should find nothing.
              <:stat
                label="Effect it found"
                value={signed(@result.details.placebo.lift)}
                hint={"likely between #{signed(@result.details.placebo.ci95.lower)} and #{signed(@result.details.placebo.ci95.upper)}, #{if @result.details.placebo.is_significant, do: "a false alarm", else: "so nothing clear"}"}
              />
            </.verdict_card>

            <.verdict_card
              verdict={
                check_verdict(
                  @result.verdicts.effect_stability,
                  "does the answer depend on the dates?"
                )
              }
              tone={check_tone(@result.verdicts.effect_stability)}
            >
              We measure over {@result.details.effect_stability.window_low} and {@result.details.effect_stability.window_high} days instead of {Diagnostics.n_post()}. The effect per day
              should stay about the same.
              <:stat
                label="Biggest change"
                value={pct_plain(@result.details.effect_stability.max_pct_change)}
                hint={"from #{fmt1(@result.details.effect_stability.lift_base)} extra visitors a day"}
              />
            </.verdict_card>

            <.verdict_card verdict="What these checks can't tell you" tone={:neutral}>
              They can show that the prediction is sound. They can't show that the posters were the
              reason. If a new train station opened next door on the same day, all five checks would
              still pass. For that you need to know what else happened, or run a proper experiment.
            </.verdict_card>
          </div>

          <.expert_terms>
            <:term name="Residual">A miss: what happened minus what was expected.</:term>
            <:term name="Mean absolute percentage error (MAPE)">The usual miss, in percent.</:term>
            <:term name="Interval coverage">How many days fall inside the range.</:term>
            <:term name="Durbin-Watson statistic">
              The score for whether the misses look random.
            </:term>
            <:term name="Placebo test">Pretending there was a change when there wasn't.</:term>
            <:term name="Sensitivity analysis">
              Changing a choice you made, such as the dates, to see whether the answer changes too.
            </:term>
          </.expert_terms>

          <p class="report-prose text-sm text-(--color-ink-soft)">
            A note for programmers: the last two checks calculate the answer three more times. The
            first three use a second run of the same method, because the first run doesn't keep the
            details they need. The label under Chart 2 shows the time for all of it.
          </p>
        </div>

        <.under_the_hood code={Diagnostics.code_snippet()} />

        <div class="mt-10 grid gap-4 md:grid-cols-3">
          <.cross_link
            navigate={~p"/trust/calibration"}
            eyebrow="How often is it right?"
            title="Five tests where we know the answer"
          >
            Five made-up cafés, five hidden answers.
          </.cross_link>
          <.cross_link
            navigate={~p"/engine/counterfactual"}
            eyebrow="How it works, step 6"
            title="Predicting what would have happened"
          >
            Where the prediction being checked here comes from.
          </.cross_link>
          <.cross_link
            navigate={~p"/trust/honesty"}
            eyebrow="Limits"
            title="What it can't do"
          >
            Where it comes from, and what is slow or missing.
          </.cross_link>
        </div>
      </div>
    </Layouts.app>
    """
  end

  # ── figure helpers ──────────────────────────────────────────────────

  defp fig1_caption(nil) do
    "Museum visitors per day. Posters go up on day #{Diagnostics.post_start()} and stay up. We measure days #{Diagnostics.post_start()} to #{Diagnostics.post_end()}."
  end

  defp fig1_caption(_result) do
    "Museum visitors per day. The dashed blue line is what BstsNx expects without posters. After day #{Diagnostics.post_start() - 1} that is a prediction, and the shading is its likely range."
  end

  defp fit_series(scenario, nil) do
    [%{points: scenario.observations, color: :ink, width: 1.5}]
  end

  defp fit_series(scenario, result) do
    [
      %{points: scenario.observations, color: :ink, width: 1.5},
      %{points: result.baseline_pre, color: :model, dash: true, width: 1.8},
      %{
        points: result.counterfactual_mean,
        x_offset: Diagnostics.post_start() - 1,
        color: :model,
        dash: true,
        width: 2.0
      }
    ]
  end

  defp fit_bands(nil), do: []

  defp fit_bands(result) do
    [
      %{
        lower: result.counterfactual_lower,
        upper: result.counterfactual_upper,
        x_offset: Diagnostics.post_start() - 1,
        fill: "var(--color-model-band)"
      }
    ]
  end

  # ── verdict helpers ─────────────────────────────────────────────────

  defp effect_verdict(%{significant?: true, cumulative: cum}) do
    "Yes, the posters probably worked. They brought in about #{fmt(cum.mean)} extra visitors."
  end

  defp effect_verdict(%{significant?: false}) do
    "Can't tell. This could easily be luck."
  end

  defp grade_line(result, scenario) do
    truth = scenario.truth.cumulative
    %{lower: lo, upper: hi} = result.cumulative

    if truth >= lo and truth <= hi do
      "BstsNx got it right: the real answer is inside its likely range. The five checks below don't know the real answer."
    else
      "BstsNx missed this time: the real answer is outside its likely range. That should happen about 1 time in 20."
    end
  end

  defp check_verdict(:pass, name), do: "Pass: #{name}"
  defp check_verdict(:warn, name), do: "Borderline: #{name}"
  defp check_verdict(:fail, name), do: "Fail: #{name}"
  defp check_verdict(:skip, name), do: "Skipped: #{name}"

  defp check_tone(:pass), do: :truth
  defp check_tone(:warn), do: :warning
  defp check_tone(:fail), do: :warning
  defp check_tone(:skip), do: :neutral

  defp cov_pct(result) do
    :erlang.float_to_binary(result.details.coverage.pct * 100.0, decimals: 1)
  end
end
