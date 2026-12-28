defmodule BstsSiteWeb.SpeedLive do
  @moduledoc """
  The quick way and the thorough way: the same question answered by three
  methods, timed live on this server.
  """
  use BstsSiteWeb, :live_view

  import BstsSite.Format

  alias BstsSite.Demos.Speed
  alias BstsSite.Demos.DefaultCache
  alias BstsSiteWeb.AsyncDemo

  @impl true
  def mount(_params, _session, socket) do
    demo = DefaultCache.get(:speed, fn -> Speed.prepare() end)

    {:ok,
     socket
     |> assign(page_title: "The quick way and the thorough way")
     |> assign(
       demo: demo,
       race: nil,
       racing: false,
       busy: false,
       error: false,
       revealed: false
     )}
  end

  @impl true
  def handle_event("race", _params, socket) do
    {:noreply, AsyncDemo.run_guarded(socket, :race, :racing, fn -> Speed.race() end)}
  end

  def handle_event("reveal_truth", _params, socket) do
    {:noreply, assign(socket, revealed: true)}
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  @impl true
  def handle_async(:race, outcome, socket) do
    {:noreply,
     AsyncDemo.handle_result(socket, outcome,
       running_flag: :racing,
       page: __MODULE__,
       apply_result: fn socket, result -> assign(socket, race: result) end
     )}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} track={:speed}>
      <div class="mx-auto max-w-4xl">
        <.section_heading level={1} eyebrow="Speed" title="The quick way and the thorough way">
          BstsNx can answer the same question in two ways. The quick way takes a fraction of a
          second, but you have to tell it how much the numbers usually jump around. The thorough way
          works that out by itself, and that takes longer. Here you can time both on the same
          question.
        </.section_heading>

        <div class="mt-6 grid gap-4 sm:grid-cols-2">
          <div class="rounded-md border border-(--color-grid) bg-(--color-paper-raised) p-5">
            <div class="font-display text-lg font-bold">The quick way</div>
            <p class="report-prose mt-2 text-sm text-(--color-ink-soft)">
              Goes through the data once. It is fast enough to start again every time you move a
              slider, so most charts on this site use it. Good for watching something all the time,
              such as a website.
            </p>
          </div>
          <div class="rounded-md border border-(--color-grid) bg-(--color-paper-raised) p-5">
            <div class="font-display text-lg font-bold">The thorough way</div>
            <p class="report-prose mt-2 text-sm text-(--color-ink-soft)">
              Tries many explanations of the data and sees which ones fit. Its likely range also
              covers what it had to work out for itself. Good for a decision you only make once,
              when a few seconds or minutes don't matter.
            </p>
          </div>
        </div>

        <.section_heading class="mt-12" eyebrow="Try it" title="A race between the two">
          An online shop gets about 100 orders a day. On day {Speed.pre_end() + 1} it starts offering
          free shipping. How many extra orders did that bring in over the next {@demo.scenario.truth.post_days} days?
        </.section_heading>

        <.figure
          no="1"
          caption="Orders per day. The dashed line is the quick way's prediction without free shipping, made only from the days before it started. The shading is the likely range."
          execution={@demo.execution}
        >
          <:legend>
            <.swatch color={:ink} label="what happened" />
            <.swatch color={:model} label="prediction without free shipping" dash />
          </:legend>
          <.line_figure
            id="speed-scenario"
            title="Orders per day, with and without free shipping"
            desc={"Daily orders for #{Speed.total()} days, with the prediction without free shipping from day #{Speed.pre_end() + 1} and its likely range."}
            height={300}
            y_label="orders per day"
            x_label="day"
            x_ticks={count_ticks(Speed.total(), 10)}
            series={[
              %{points: @demo.scenario.observations, color: :ink, width: 1.5},
              %{
                points: @demo.counterfactual_mean,
                x_offset: Speed.pre_end(),
                color: :model,
                dash: true,
                width: 2.0
              }
            ]}
            bands={[
              %{
                lower: @demo.band_lower,
                upper: @demo.band_upper,
                x_offset: Speed.pre_end(),
                fill: "var(--color-model-band)"
              }
            ]}
            vlines={[%{x: Speed.pre_end(), label: "free shipping starts"}]}
          />
        </.figure>

        <div class="mt-6 flex flex-wrap items-center gap-3">
          <button
            id="race-button"
            type="button"
            phx-click="race"
            disabled={@racing}
            class="btn btn-outline font-data text-sm"
          >
            {race_button_label(@racing, @race)}
          </button>
          <span class="font-data text-xs text-(--color-ink-faint)">
            runs three methods on this data and times each one
          </span>
        </div>

        <.verdict_card
          :if={@busy}
          role="status"
          aria-live="polite"
          verdict="The server is busy with other visitors. Try again in a moment."
          tone={:warning}
          class="mt-4"
        >
          We only run a few long calculations at a time, so the site stays quick for everyone.
        </.verdict_card>

        <.verdict_card
          :if={@error}
          role="alert"
          aria-live="polite"
          verdict="Something went wrong on our side. Reload the page to try again."
          tone={:warning}
          class="mt-4"
        />

        <%= if @race do %>
          <.figure
            no="2"
            caption="How long each method took, in milliseconds (thousandths of a second). There are two quick methods: one predicts ahead, the other fills in a gap in the data."
          >
            <:legend>
              <.swatch color={:ink} label="time taken" />
            </:legend>
            <.bar_figure
              id="race-latency"
              title="Time taken by each method"
              desc="One bar for each method showing how many milliseconds it took on this server."
              unit=" ms"
              height={180}
              items={
                for lane <- @race.lanes do
                  %{label: lane.label, value: lane.ms, color: :ink}
                end
              }
            />
          </.figure>

          <.figure
            no="3"
            caption={"What each method answered: extra orders from free shipping over #{@demo.scenario.truth.post_days} days. The thin black lines are the likely ranges."}
          >
            <:legend>
              <.swatch color={:lift} label="extra orders (estimate)" />
              <.swatch :if={@revealed} color={:truth} label="real answer" />
            </:legend>
            <.bar_figure
              id="race-answers"
              title="Each method's answer"
              desc="One bar for each method with its estimated extra orders and likely range, and the real answer once shown."
              unit=" orders"
              height={200}
              items={answer_items(@race, @demo, @revealed)}
            />
          </.figure>

          <p class="report-prose text-sm text-(--color-ink-soft)">
            The two quick answers are within {fmt1(fast_lane_gap(@race))} orders of each other. They
            agree this closely because the free shipping never ended. The method that fills gaps can use data
            from after the gap as well as before it, and here there is none after. If the free
            shipping had stopped halfway, the two could give quite different answers.
          </p>

          <div class="mt-4 grid gap-4 sm:grid-cols-[1fr_minmax(240px,0.8fr)]">
            <.verdict_card verdict={verdict_line(@race)} tone={:lift}>
              <:stat
                label="Fastest"
                value={"#{fmt_ms(fastest(@race).ms)} ms"}
                hint={"#{fastest(@race).label}"}
              />
              <:stat label="Thorough" value={"#{fmt_ms(mcmc_lane(@race).ms)} ms"} />
              <:stat
                label="How much longer"
                value={Speed.how_much_longer(@race.speedup)}
                hint="thorough compared with predicting ahead"
              />
            </.verdict_card>

            <.reveal_truth
              revealed={@revealed}
              truth={"Free shipping brought in #{fmt(@demo.scenario.truth.lift_per_day)} extra orders a day. Over #{@demo.scenario.truth.post_days} days, that is #{fmt(@demo.scenario.truth.cumulative_lift)}."}
              grade={grade_line(@race, @demo.scenario.truth)}
            />
          </div>
        <% end %>

        <p class="report-prose mt-6 text-sm text-(--color-ink-soft)">
          The times are measured when you press the button, so they depend on how busy this server is.
        </p>

        <.expert_terms>
          <:term name="Kalman filter">
            The quick way. <code>BstsNx.Operational</code>
            predicts ahead. <code>CausalImpact.estimate_from_filter</code>
            fills the gap. You give both of them the variances, the sizes of the random movement.
          </:term>
          <:term name="Gibbs sampling, a kind of MCMC">
            The thorough way. <code>CausalImpact.estimate</code> learns the variances from the data.
          </:term>
          <:term name="Posterior samples">
            The tries. This race uses {Speed.mcmc_samples()}. Real work uses hundreds or thousands.
          </:term>
          <:term name="Structured or seasonal models">
            Models with a repeating pattern. With the thorough way they take minutes, so run them in
            the background, not while someone is waiting.
          </:term>
          <:term name="Nx backend">
            What does the arithmetic. This server uses <code>{backend_name(@demo.execution)}</code>.
            <%= if backend_name(@demo.execution) =~ "EXLA" do %>
              It compiles the calculations to fast machine code.
            <% else %>
              That is plain Elixir. Installing EXLA makes the thorough way much faster.
            <% end %>
          </:term>
        </.expert_terms>

        <.under_the_hood code={Speed.code_snippet()} />

        <div class="mt-8 grid gap-4 md:grid-cols-3">
          <.cross_link
            navigate={~p"/engine/kalman"}
            eyebrow="How it works, step 2"
            title="Finding the real value behind shaky measurements"
          >
            The simple method behind the quick way.
          </.cross_link>
          <.cross_link
            navigate={~p"/engine/gibbs"}
            eyebrow="How it works, step 4"
            title="Working out how random the data is"
          >
            What the thorough way does with its extra time.
          </.cross_link>
          <.cross_link
            navigate={~p"/demos/anomaly"}
            eyebrow="Example: a website"
            title="Is the website slowing down?"
          >
            A job that needs the quick way.
          </.cross_link>
        </div>
      </div>
    </Layouts.app>
    """
  end

  # -- Race presentation -------------------------------------------------------

  defp answer_items(race, demo, revealed) do
    lanes =
      for lane <- race.lanes do
        %{
          label: lane.label,
          value: lane.cumulative.mean,
          lower: lane.cumulative.lower,
          upper: lane.cumulative.upper,
          color: :lift
        }
      end

    if revealed do
      lanes ++
        [%{label: "real answer", value: demo.scenario.truth.cumulative_lift, color: :truth}]
    else
      lanes
    end
  end

  defp fastest(race), do: Enum.min_by(race.lanes, & &1.ms)

  defp mcmc_lane(race), do: Enum.find(race.lanes, &(&1.id == :mcmc))

  defp fast_lane_gap(race) do
    op = Enum.find(race.lanes, &(&1.id == :operational))
    filt = Enum.find(race.lanes, &(&1.id == :filter))
    abs(op.cumulative.mean - filt.cumulative.mean) |> max(0.1)
  end

  defp verdict_line(%{mean_spread: spread}) when spread < 1,
    do: "All three methods land within 1 order of each other."

  defp verdict_line(race) do
    "All three methods land within #{fmt(race.mean_spread)} orders of each other."
  end

  defp grade_line(race, truth) do
    %{n: n, of: of_n} = BstsSite.Demos.Speed.coverage(race, truth.cumulative_lift)

    case n do
      ^of_n ->
        "All #{of_n} methods got it right: the real answer is inside each likely range."

      0 ->
        "All of them missed this time: the real answer is outside every likely range. That should be rare."

      _ ->
        "#{n} of the #{of_n} methods got it right, with the real answer inside their likely range."
    end
  end

  defp race_button_label(true, _race), do: "Racing…"
  defp race_button_label(false, nil), do: "Start the race"
  defp race_button_label(false, _race), do: "Race again"

  # "{Nx.BinaryBackend, []}" -> "Nx.BinaryBackend"
  defp backend_name(%{backend: backend}) when is_binary(backend) do
    case Regex.run(~r/[A-Za-z0-9_.]*Backend/, backend) do
      [name] -> name
      _ -> backend
    end
  end

  defp backend_name(_execution), do: "Nx.BinaryBackend"

  # -- Formatting --------------------------------------------------------------

  defp fmt_ms(v) when is_number(v) do
    if v < 100 do
      :erlang.float_to_binary(v * 1.0, decimals: 1)
    else
      :erlang.float_to_binary(v * 1.0, decimals: 0)
    end
  end
end
