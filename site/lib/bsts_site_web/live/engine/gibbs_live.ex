defmodule BstsSiteWeb.Engine.GibbsLive do
  @moduledoc """
  Engine chapter: the Gibbs sampler, watched live.

  The MCMC runs for real in a `start_async` (guarded by the Limiter), then
  the finished chains are replayed a few iterations per tick so visitors see
  the trace grow and R-hat settle, exactly as the draws happened, at a pace
  a human can follow. The caption says so.
  """
  use BstsSiteWeb, :live_view

  import BstsSite.Format

  alias BstsSite.Demos.Gibbs
  alias BstsSiteWeb.AsyncDemo

  @reveal_per_tick 3
  @tick_ms 100

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(page_title: "Working out how random the data is")
     |> assign(scenario: Gibbs.scenario())
     |> assign(run: nil, running: false, busy: false, error: false, replaying: false)
     |> assign(shown: 0, r_hat_shown: :nan, revealed: false)
     |> AsyncDemo.open_with_default(:gibbs_run,
       key: :sample,
       work: &default_fit/0,
       apply_cached: fn socket, run ->
         # A cached run opens finished; "run it again" replays it draw by draw.
         assign(socket,
           run: run,
           shown: run.total,
           r_hat_shown: Gibbs.r_hat_prefix(run.obs_var_traces, run.total)
         )
       end
     )}
  end

  @doc "The default run every visitor opens on (also primed at boot)."
  def default_fit, do: Gibbs.sample(Gibbs.scenario().observations)

  @impl true
  def handle_event("run", _params, %{assigns: %{replaying: true}} = socket),
    do: {:noreply, socket}

  def handle_event("run", _params, socket) do
    observations = socket.assigns.scenario.observations

    socket =
      assign(socket,
        run: nil,
        shown: 0,
        r_hat_shown: :nan,
        revealed: false
      )

    {:noreply, AsyncDemo.run_guarded(socket, :sample, fn -> Gibbs.sample(observations) end)}
  end

  def handle_event("reveal_truth", _params, socket) do
    {:noreply, assign(socket, revealed: true)}
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  @impl true
  def handle_async(:sample, outcome, socket) do
    {:noreply,
     AsyncDemo.handle_result(socket, outcome,
       page: __MODULE__,
       apply_result: fn socket, run ->
         Process.send_after(self(), :tick, @tick_ms)
         assign(socket, run: run, replaying: true, shown: 0)
       end
     )}
  end

  @impl true
  def handle_info(:tick, %{assigns: %{replaying: true, run: %{} = run}} = socket) do
    shown = min(socket.assigns.shown + @reveal_per_tick, run.total)
    r_hat = Gibbs.r_hat_prefix(run.obs_var_traces, shown)

    socket = assign(socket, shown: shown, r_hat_shown: r_hat)

    if shown < run.total do
      Process.send_after(self(), :tick, @tick_ms)
      {:noreply, socket}
    else
      {:noreply, assign(socket, replaying: false)}
    end
  end

  def handle_info(:tick, socket), do: {:noreply, socket}

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} track={:engine}>
      <div class="mx-auto max-w-4xl">
        <.section_heading
          level={1}
          eyebrow="How it works, step 4"
          title="Working out how random the data is"
        >
          A sensor measures how high a river is, but waves keep knocking it about. When the reading
          jumps, did the river rise, or was it a wave? You could tell if you knew how rough the
          waves usually are. Nobody has told you, so you have to work that out from the readings
          themselves.
        </.section_heading>
        <.mantra active={:decompose} class="mb-6" />

        <.figure
          no="1"
          caption={"#{@scenario.n} readings of the river's height. Some of the movement is the river. The rest is waves."}
        >
          <:legend>
            <.swatch color={:ink} label="sensor readings" />
          </:legend>
          <.line_figure
            id="gibbs-data"
            title="River height readings"
            desc="120 readings of a river's height that wander over time and jump around from reading to reading."
            height={260}
            y_label="river height in cm"
            x_label="reading"
            x_ticks={count_ticks(@scenario.n, 20)}
            series={[%{points: @scenario.observations, color: :ink, width: 1.5}]}
          />
        </.figure>

        <div class="report-prose text-sm text-(--color-ink-soft)">
          <p>
            There are two things we don't know: where the river really was, and how rough the waves
            are. If you knew either one, the other would be easy. So the computer goes back and
            forth between them:
          </p>
          <ol class="my-3 list-decimal space-y-1 pl-5">
            <li>Guess how rough the waves are.</li>
            <li>Using that guess, work out where the river could have been.</li>
            <li>Using that river, make a better guess at how rough the waves are.</li>
            <li>Go back to 2 and repeat.</li>
          </ol>
          <p>
            It starts with a bad guess on purpose. After enough rounds the guesses stop drifting and
            settle around one value. They keep wobbling a little, and that is useful: the size of
            the wobble shows how sure you can be. To make sure it isn't fooling itself, we do the
            whole thing {Gibbs.num_chains()} times and check that all {Gibbs.num_chains()} runs
            settle in the same place.
          </p>
        </div>

        <div class="mt-6 flex flex-wrap items-center gap-4">
          <button
            type="button"
            id="gibbs-run"
            phx-click="run"
            disabled={@running or @replaying}
            class="btn btn-primary font-data"
          >
            {if @run || @running, do: "Watch it guess", else: "Start guessing"}
          </button>
          <span
            :if={@running}
            role="status"
            aria-live="polite"
            aria-busy="true"
            class="font-data text-xs text-(--color-ink-soft) motion-safe:animate-pulse"
          >
            guessing: {Gibbs.num_chains()} runs of {Gibbs.burn_in() + Gibbs.num_samples()} rounds each…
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
          We only run a few long calculations at a time, so the site stays quick for everyone.
        </.verdict_card>

        <.verdict_card
          :if={@error}
          class="mt-4"
          role="alert"
          aria-live="polite"
          tone={:warning}
          verdict="Something went wrong on our side. Reload the page to try again."
        />

        <section :if={@run}>
          <div class="mt-6 flex flex-wrap items-center gap-3 font-data text-xs text-(--color-ink-soft)">
            <span class="tabular-nums">round {@shown} of {@run.total}</span>
            <span class={[
              "rounded-full border px-2.5 py-0.5 tabular-nums",
              rhat_chip_class(@r_hat_shown)
            ]}>
              agreement score {fmt_rhat(@r_hat_shown)}
            </span>
            <span>{rhat_note(@r_hat_shown, @shown, @run.total)}</span>
          </div>

          <.figure
            no="2"
            caption={"The guess at how rough the waves are, round by round, with one line for each of the #{Gibbs.num_chains()} runs. When the lines sit on top of each other, the runs agree."}
            execution={@run.execution}
          >
            <:legend>
              <.swatch
                color={:model}
                label={"guesses (#{Gibbs.num_chains()} shades for #{Gibbs.num_chains()} runs)"}
              />
            </:legend>
            <.line_figure
              id="gibbs-trace"
              title="Guesses at how rough the waves are, round by round"
              desc="One line for each run, showing its guess in every round."
              height={280}
              y_label="guess: how far waves throw a reading off, in cm"
              x_label="round"
              x_domain={{0, @run.total - 1}}
              x_ticks={count_ticks(@run.total, 10)}
              y_domain={size_domain(@run.trace_domain)}
              series={trace_series(@run, @shown)}
            />
          </.figure>

          <div :if={!@replaying} class="report-prose text-sm text-(--color-ink-soft)">
            We threw away the first {Gibbs.burn_in()} rounds of each run, when it was still moving
            away from its bad starting guess. The rounds that are left give the answer: not one
            number, but a pile of good guesses.
          </div>

          <div :if={!@replaying}>
            <.figure
              no="3"
              caption={"How rough are the waves? All #{@run.obs_var_summary.n} guesses from the #{Gibbs.num_chains()} runs, stacked up."}
              execution={@run.execution}
            >
              <:legend>
                <.swatch color={:model} label="number of guesses" />
                <.swatch :if={@revealed} color={:truth} label="real answer" dash />
              </:legend>
              <.histogram
                id="gibbs-hist-obs"
                title="Guesses at how rough the waves are"
                desc="A bar chart of how many guesses landed on each value, with the real answer marked once shown."
                x_label="how far waves throw a reading off, in cm"
                values={sizes(@run.obs_var_traces)}
                bins={24}
                vlines={truth_vlines(@revealed, size(@scenario.truth.obs_var))}
              />
            </.figure>

            <.figure
              no="4"
              caption={"How fast does the river itself change? The same #{@run.process_var_summary.n} rounds also gave guesses for this."}
              execution={@run.execution}
            >
              <:legend>
                <.swatch color={:model} label="number of guesses" />
                <.swatch :if={@revealed} color={:truth} label="real answer" dash />
              </:legend>
              <.histogram
                id="gibbs-hist-process"
                title="Guesses at how fast the river changes"
                desc="A bar chart of how many guesses landed on each value, with the real answer marked once shown."
                x_label="how much the river changes between readings, in cm"
                values={sizes(@run.process_var_traces)}
                bins={24}
                vlines={truth_vlines(@revealed, size(@scenario.truth.process_var))}
              />
            </.figure>

            <div class="grid gap-4 sm:grid-cols-[1fr_minmax(240px,0.8fr)]">
              <.verdict_card
                verdict={verdict_line(@r_hat_shown)}
                tone={if converged?(@r_hat_shown), do: :truth, else: :warning}
              >
                With only {@scenario.n} readings, BstsNx can't pin the answers down exactly. The
                likely ranges say how close it got.
                <:stat
                  label="Waves throw a reading off by"
                  value={"about ±#{fmt1(average(sizes(@run.obs_var_traces)))} cm"}
                  hint={size_range(@run.obs_var_summary)}
                />
                <:stat
                  label="The river changes between readings by"
                  value={"about ±#{fmt1(average(sizes(@run.process_var_traces)))} cm"}
                  hint={size_range(@run.process_var_summary)}
                />
              </.verdict_card>

              <.reveal_truth
                revealed={@revealed}
                truth={"Waves throw each reading off by about ±#{fmt1(size(@scenario.truth.obs_var))} cm, and the river changes by about ±#{fmt1(size(@scenario.truth.process_var))} cm between readings."}
                grade={grade_line(@run, @scenario.truth)}
              />
            </div>
          </div>
        </section>

        <.expert_terms>
          <:term name="Gibbs sampling">
            The back-and-forth method above. It is one kind of Markov chain Monte Carlo (MCMC).
          </:term>
          <:term name="Chain">One run.</:term>
          <:term name="Burn-in">The early rounds that get thrown away.</:term>
          <:term name="Posterior distribution">The pile of good guesses.</:term>
          <:term name="Variance">
            The size of the random movement, squared. The code works with variances. This page shows
            their square roots, in centimeters, because they are easier to picture.
          </:term>
          <:term name="R-hat">
            The agreement score. 1.0 means the runs agree perfectly. Above 1.05, don't trust the
            result yet.
          </:term>
          <:term :if={@run} name="Effective sample size">
            Each guess starts from the one before, so {@run.obs_var_summary.n} guesses hold less
            information than {@run.obs_var_summary.n} separate ones. Here they are worth about {fmt_ess(
              @run.ess_obs_var
            )}.
          </:term>
        </.expert_terms>

        <.under_the_hood code={Gibbs.code_snippet()} />

        <div class="mt-10 grid gap-4 md:grid-cols-3">
          <.cross_link
            navigate={~p"/engine/smoother"}
            eyebrow="Back: step 3"
            title="Looking back makes it more accurate"
          >
            How BstsNx works out where the river could have been.
          </.cross_link>
          <.cross_link
            navigate={~p"/engine/compose"}
            eyebrow="Next: step 5"
            title="Building a model from simple parts"
          >
            Real numbers often follow patterns, such as busy weekdays. Add those in.
          </.cross_link>
          <.cross_link
            navigate={~p"/speed"}
            eyebrow="Speed"
            title="The quick way and the thorough way"
          >
            All this guessing takes time. See how much, and when it is worth it.
          </.cross_link>
        </div>
      </div>
    </Layouts.app>
    """
  end

  # ── view helpers ────────────────────────────────────────────────────

  defp trace_series(run, shown) do
    n = length(run.obs_var_traces)

    run.obs_var_traces
    |> Enum.with_index()
    |> Enum.map(fn {trace, i} ->
      # Shades from 0.4 up to 1.0, evenly spaced, however many chains there are.
      opacity = 0.4 + 0.6 * i / max(n - 1, 1)
      points = trace |> Enum.take(shown) |> Enum.map(&size/1)
      %{points: points, color: :model, width: 1.6, opacity: opacity}
    end)
  end

  # The sampler works with variances (squared cm). The page shows their square
  # roots: the typical size of the movement, in cm. Square roots keep the
  # order of the draws, so the 95% range carries over directly.
  defp size(variance), do: :math.sqrt(max(variance, 0.0))
  defp sizes(traces), do: traces |> List.flatten() |> Enum.map(&size/1)
  defp size_domain({low, high}), do: {size(low), size(high)}
  defp average(values), do: Enum.sum(values) / length(values)

  defp size_range(%{lower: lower, upper: upper}) do
    "likely between ±#{fmt1(size(lower))} and ±#{fmt1(size(upper))}"
  end

  defp truth_vlines(false, _truth), do: []
  defp truth_vlines(true, truth), do: [%{x: truth, label: "real answer", color: :truth}]

  defp converged?(r_hat), do: is_number(r_hat) and r_hat < 1.05

  defp rhat_chip_class(:nan), do: "border-(--color-ink-faint) text-(--color-ink-faint)"

  defp rhat_chip_class(r_hat) do
    if converged?(r_hat),
      do: "border-(--color-truth) text-(--color-truth)",
      else: "border-(--color-warning) text-(--color-warning)"
  end

  defp rhat_note(:nan, _shown, _total), do: "too early to compare the runs"

  defp rhat_note(r_hat, shown, total) do
    cond do
      converged?(r_hat) and shown >= total -> "close to 1, so the runs agree"
      converged?(r_hat) -> "close to 1, so the runs are starting to agree"
      true -> "too far above 1, so the runs still disagree"
    end
  end

  defp verdict_line(r_hat) do
    if converged?(r_hat) do
      "All the runs settled in the same place."
    else
      "The runs don't fully agree yet, so don't trust these answers."
    end
  end

  defp grade_line(run, truth) do
    obs_in = Gibbs.recovered?(run.obs_var_summary, truth.obs_var)
    process_in = Gibbs.recovered?(run.process_var_summary, truth.process_var)

    case {obs_in, process_in} do
      {true, true} ->
        "BstsNx got both right: each real answer is inside its likely range."

      {true, false} ->
        "BstsNx got the waves right but missed the river: that real answer is outside its likely range."

      {false, true} ->
        "BstsNx got the river right but missed the waves: that real answer is outside its likely range."

      {false, false} ->
        "BstsNx missed both this time: the real answers are outside their likely ranges. That should be rare."
    end
  end

  # ── formatting ──────────────────────────────────────────────────────

  defp fmt_rhat(:nan), do: "n/a"
  defp fmt_rhat(v) when is_number(v), do: :erlang.float_to_binary(v * 1.0, decimals: 3)

  defp fmt_ess(:nan), do: "n/a"
  defp fmt_ess(v), do: Integer.to_string(v)
end
