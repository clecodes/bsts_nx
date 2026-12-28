defmodule BstsSiteWeb.Demos.DemandLive do
  @moduledoc """
  How much coffee should we order? Predict three weeks of sales many times
  over, then pick the order that is big enough in most of them.
  """
  use BstsSiteWeb, :live_view

  import BstsSite.Format

  alias BstsSite.Demos.Demand
  alias BstsSiteWeb.AsyncDemo

  @impl true
  def mount(_params, _session, socket) do
    scenario = Demand.scenario()

    {:ok,
     socket
     |> assign(page_title: "How much coffee should we order?")
     |> assign(
       scenario: scenario,
       forecast: nil,
       decision: nil,
       coverage: nil,
       service_level: 95,
       running: false,
       busy: false,
       error: false,
       revealed: false
     )
     |> AsyncDemo.open_with_default(:demand_fit,
       key: :fit,
       work: &default_fit/0,
       apply_cached: &apply_forecast/2
     )}
  end

  @doc "The default fit every visitor opens on (also primed at boot)."
  def default_fit, do: Demand.fit_and_forecast(Demand.scenario())

  defp apply_forecast(socket, forecast) do
    assign(socket,
      forecast: forecast,
      decision: Demand.decision(forecast, socket.assigns.service_level),
      coverage: Demand.coverage(forecast, socket.assigns.scenario.future)
    )
  end

  @impl true
  def handle_event("fit", _params, socket) do
    scenario = socket.assigns.scenario

    {:noreply, AsyncDemo.run_guarded(socket, :fit, fn -> Demand.fit_and_forecast(scenario) end)}
  end

  def handle_event("service", %{"service_level" => level}, socket) do
    service_level = Demand.clamp(level, Demand.service_range())

    decision =
      case socket.assigns.forecast do
        nil -> nil
        forecast -> Demand.decision(forecast, service_level)
      end

    {:noreply, assign(socket, service_level: service_level, decision: decision)}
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
       apply_result: &apply_forecast/2
     )}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} track={:questions}>
      <div class="mx-auto max-w-4xl">
        <.section_heading
          level={1}
          eyebrow="Example: a shop's next order"
          title="How much coffee should we order?"
        >
          A shop sells around {fmt(@scenario.history_mean)} bags of coffee a day. One order has to
          last the next {Demand.horizon()} days. Order too little and you run out. Order too much
          and bags sit on the shelf. BstsNx looks at the last {Demand.history_days()} days and
          imagines the next three weeks {Demand.num_samples()} times, each a little different. Then
          you choose how sure you want to be of not running out. We made up the sales, so we also
          know what really sold in those three weeks.
        </.section_heading>

        <.mantra active={:project} />

        <div class="mt-6 flex flex-wrap items-center gap-4">
          <button
            type="button"
            phx-click="fit"
            disabled={@running}
            class="btn btn-primary font-data text-sm"
          >
            {if @forecast, do: "Predict again", else: "Predict the next three weeks"}
          </button>
          <span
            :if={@running}
            role="status"
            aria-live="polite"
            aria-busy="true"
            class="motion-safe:animate-pulse font-data text-xs text-(--color-ink-soft)"
          >
            imagining the next three weeks {Demand.num_samples()} times…
          </span>
        </div>

        <form :if={@forecast} id="service-form" phx-change="service" class="mt-5 max-w-md">
          <.param_slider
            name="service_level"
            label="How sure do you want to be of not running out?"
            min={Demand.service_range().first}
            max={Demand.service_range().last}
            value={@decision.service_level}
            display={"#{@decision.service_level}% sure"}
          />
        </form>

        <.figure
          no="1"
          caption={
            if @forecast,
              do:
                "Bags of coffee sold per day. The dashed line is the prediction for the next #{Demand.horizon()} days. Half of the #{@forecast.n_draws} imagined futures fall in the dark band, and 95% fall in the light one.",
              else:
                "Bags of coffee sold per day over the last #{Demand.history_days()} days. The empty space on the right is what we need to predict."
          }
          execution={@forecast && @forecast.execution}
        >
          <:legend>
            <.swatch color={:ink} label="sold so far" />
            <.swatch :if={@forecast} color={:model} label="prediction" dash />
            <.swatch :if={@revealed} color={:truth} label="what really sold" />
          </:legend>
          <.line_figure
            id="demand-fan"
            title="Bags of coffee sold per day"
            desc="Daily sales before the order is placed, then the prediction for the next three weeks with its likely ranges, and what really sold once shown."
            height={320}
            y_label="bags per day"
            x_label="day"
            x_ticks={count_ticks(Demand.history_days() + Demand.horizon(), 20)}
            x_domain={{0, Demand.history_days() + Demand.horizon() - 1}}
            series={fan_series(@scenario, @forecast, @revealed)}
            bands={fan_bands(@forecast)}
            vlines={[%{x: Demand.history_days(), label: "order today"}]}
          />
        </.figure>

        <div :if={@busy} class="my-6">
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
          class="my-6"
          role="alert"
          aria-live="polite"
          tone={:warning}
          verdict="Something went wrong on our side. Reload the page to try again."
        />

        <section :if={@forecast}>
          <.figure
            no="2"
            caption={"Total bags sold over #{Demand.horizon()} days in each imagined future. The dashed line is your order. Futures to the right of it are the ones where you run out."}
            execution={@forecast.execution}
          >
            <:legend>
              <.swatch color={:model} label="your order" dash />
              <.swatch :if={@revealed} color={:truth} label="what really sold" dash />
            </:legend>
            <.histogram
              id="demand-totals"
              title="Total bags sold in each imagined future"
              desc="A bar chart of how many imagined futures sold each total, with markers for the order and, once shown, what really sold."
              x_label={"bags sold over #{Demand.horizon()} days"}
              values={@forecast.totals}
              bins={16}
              height={200}
              vlines={total_vlines(@decision, @scenario, @revealed)}
            />
          </.figure>

          <div class="grid gap-4 sm:grid-cols-[1fr_minmax(240px,0.8fr)]">
            <.verdict_card
              verdict={"Order #{fmt(@decision.order_units)} bags to be #{@decision.service_level}% sure of not running out."}
              tone={verdict_tone(@decision, @scenario, @revealed)}
            >
              That is what we expect to sell, plus {fmt(@decision.safety_stock)} spare bags in case
              sales are higher.
              <:stat label="Expected sales" value={"#{fmt(@decision.expected_total)} bags"} />
              <:stat label="Spare bags" value={"+#{fmt(@decision.safety_stock)}"} />
              <:stat
                label="Futures where you run out"
                value={"#{@decision.exceed_draws} of #{@decision.n_draws}"}
              />
            </.verdict_card>

            <.reveal_truth
              revealed={@revealed}
              truth={"The shop really sold #{fmt(@scenario.truth.future_total)} bags over the next #{Demand.horizon()} days, about #{fmt(@scenario.truth.future_daily_mean)} a day."}
              grade={grade_line(@decision, @coverage, @scenario)}
            />
          </div>

          <.section_heading
            class="mt-12"
            eyebrow="A bit more detail"
            title="Why not use a simple formula?"
          >
            A common textbook formula says {fmt(@decision.naive_safety_stock)} spare bags are
            enough. It treats every day as a separate roll of the dice, so good days and bad days
            cancel out. Real sales don't work like that. When coffee gets popular, it tends to stay
            popular for a while, and several high days arrive in a row. Each imagined future
            includes those runs of high days. The formula leaves them out.
          </.section_heading>

          <.expert_terms>
            <:term name="Forecast">The prediction.</:term>
            <:term name="Service level">How sure you want to be of not running out.</:term>
            <:term name="Safety stock">The spare bags.</:term>
            <:term name="Posterior draws, or trajectories">The imagined futures.</:term>
            <:term name="Autocorrelation">
              High days following high days, and low days following low ones.
            </:term>
          </.expert_terms>

          <.under_the_hood code={Demand.code_snippet()} />
        </section>

        <div class="mt-12 grid gap-4 sm:grid-cols-2">
          <.cross_link
            navigate={~p"/engine/gibbs"}
            eyebrow="How it works, step 4"
            title="Working out how random the data is"
          >
            Each imagined future starts with a guess at how much sales jump around. This page shows
            how BstsNx makes those guesses.
          </.cross_link>
          <.cross_link
            navigate={~p"/trust/calibration"}
            eyebrow="Can I trust it?"
            title="Five tests where we know the answer"
          >
            How often is the real answer inside the likely range?
          </.cross_link>
        </div>
      </div>
    </Layouts.app>
    """
  end

  # ── figure data ─────────────────────────────────────────────────────

  defp fan_series(scenario, nil, _revealed) do
    [%{points: scenario.history, color: :ink, width: 1.5}]
  end

  defp fan_series(scenario, forecast, revealed) do
    offset = Demand.history_days()

    base = [
      %{points: scenario.history, color: :ink, width: 1.5},
      %{points: forecast.mean, x_offset: offset, color: :model, dash: true, width: 2.0}
    ]

    if revealed do
      base ++ [%{points: scenario.future, x_offset: offset, color: :truth, width: 1.75}]
    else
      base
    end
  end

  defp fan_bands(nil), do: []

  defp fan_bands(forecast) do
    offset = Demand.history_days()

    [
      %{
        lower: forecast.fan95.lower,
        upper: forecast.fan95.upper,
        x_offset: offset,
        fill: "var(--color-model-band)"
      },
      %{
        lower: forecast.band50.lower,
        upper: forecast.band50.upper,
        x_offset: offset,
        fill: "var(--color-model-band)"
      }
    ]
  end

  defp total_vlines(decision, scenario, revealed) do
    order = [
      %{x: decision.order_units, label: "order #{fmt(decision.order_units)}", color: :model}
    ]

    if revealed do
      order ++
        [
          %{
            x: scenario.truth.future_total,
            label: "really sold #{fmt(scenario.truth.future_total)}",
            color: :truth
          }
        ]
    else
      order
    end
  end

  # ── verdict & grade ─────────────────────────────────────────────────

  defp verdict_tone(_decision, _scenario, false), do: :neutral

  defp verdict_tone(decision, scenario, true) do
    if decision.order_units >= scenario.truth.future_total, do: :truth, else: :warning
  end

  defp grade_line(decision, coverage, scenario) do
    actual = scenario.truth.future_total
    order = decision.order_units

    outcome =
      if order >= actual do
        "Your order of #{fmt(order)} bags would have been enough, with #{fmt(order - actual)} left over."
      else
        "Your order of #{fmt(order)} bags would have run out, #{fmt(actual - order)} short. " <>
          "At #{decision.service_level}% sure, you accept that happening about #{100 - decision.service_level} times in 100."
      end

    outcome <>
      " On #{coverage} of the #{Demand.horizon()} days, daily sales were inside the light band in Chart 1."
  end
end
