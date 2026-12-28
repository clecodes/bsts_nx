defmodule BstsSiteWeb.Demos.MarketingLive do
  @moduledoc """
  /demos/marketing: "Did the campaign actually work?"

  Two lanes on the same planted data: an instant filter lane so the page is
  never empty, and the full Bayesian lane behind a button and the limiter.
  """
  use BstsSiteWeb, :live_view

  import BstsSite.Format

  alias BstsSite.Demos.Marketing
  alias BstsSite.Demos.DefaultCache
  alias BstsSiteWeb.AsyncDemo

  @impl true
  def mount(_params, _session, socket) do
    %{scenario: scenario, fast: fast} =
      DefaultCache.get(:marketing, fn ->
        defaults = Marketing.defaults()
        scenario = Marketing.scenario(defaults.lift, defaults.noise_sd)
        %{scenario: scenario, fast: Marketing.fast_lane(scenario)}
      end)

    {:ok,
     socket
     |> assign(page_title: "Did the campaign actually work?")
     |> assign(scenario: scenario, fast: fast, mcmc: nil)
     |> assign(running: false, busy: false, error: false, revealed: false)
     |> AsyncDemo.open_with_default(:marketing_mcmc,
       key: :mcmc,
       work: &default_fit/0,
       apply_cached: fn socket, result -> assign(socket, mcmc: result) end
     )}
  end

  @doc "The default-parameter fit every visitor opens on (also primed at boot)."
  def default_fit do
    defaults = Marketing.defaults()
    Marketing.fit(defaults.lift, defaults.noise_sd)
  end

  @impl true
  def handle_event("adjust", %{"lift" => lift, "noise" => noise}, socket) do
    scenario = Marketing.scenario(lift, noise)
    fast = Marketing.fast_lane(scenario)

    # New data invalidates the thorough result and covers the real answer again.
    {:noreply,
     assign(socket,
       scenario: scenario,
       fast: fast,
       mcmc: nil,
       revealed: false,
       busy: false,
       error: false
     )}
  end

  def handle_event("run_mcmc", _params, socket) do
    %{lift: lift, noise_sd: noise_sd} = socket.assigns.scenario

    {:noreply, AsyncDemo.run_guarded(socket, :mcmc, fn -> Marketing.fit(lift, noise_sd) end)}
  end

  def handle_event("reveal_truth", _params, socket) do
    {:noreply, assign(socket, revealed: true)}
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  @impl true
  def handle_async(:mcmc, outcome, socket) do
    {:noreply,
     AsyncDemo.handle_result(socket, outcome,
       page: __MODULE__,
       stale?: fn result, socket ->
         %{lift: lift, noise_sd: noise_sd} = socket.assigns.scenario
         result.scenario.lift != lift or result.scenario.noise_sd != noise_sd
       end,
       apply_result: fn socket, result -> assign(socket, mcmc: result) end
     )}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} track={:questions}>
      <section class="mx-auto max-w-4xl">
        <.section_heading
          level={1}
          eyebrow="Example: an online shop"
          title="Did the ads bring in more orders?"
        >
          An online shop gets about 200 orders a day. On day 61 it starts running ads, and they run
          for 30 days. Some of the orders after that came from the ads, and some would have come in
          anyway. BstsNx looks at the 60 days before the ads, predicts the next 30 without them,
          and compares. We made up the orders, so you decide what the ads really do.
        </.section_heading>

        <form id="marketing-controls" phx-change="adjust" class="grid gap-x-10 gap-y-3 sm:grid-cols-2">
          <.param_slider
            name="lift"
            label="What the ads really do"
            min={Marketing.lift_range().first}
            max={Marketing.lift_range().last}
            value={@scenario.lift}
            display={
              if @scenario.lift == 0, do: "nothing at all", else: "+#{@scenario.lift} orders a day"
            }
          />
          <.param_slider
            name="noise"
            label="Random ups and downs"
            min={Marketing.noise_range().first}
            max={Marketing.noise_range().last}
            value={@scenario.noise_sd}
            display={"about ±#{@scenario.noise_sd} orders a day"}
          />
        </form>

        <.figure
          no="1"
          caption="Orders per day. The black line is what happened. The dashed blue line is the prediction without the ads, and the blue shading shows how far off it could easily be. The pink shading is the difference."
          execution={@fast.execution}
        >
          <:legend>
            <.swatch color={:ink} label="what happened" />
            <.swatch color={:model} label="prediction without ads" dash />
            <.swatch color={:lift} label="difference" />
          </:legend>
          <.line_figure
            id="marketing-fast"
            title="Orders per day, with and without the ads"
            desc="Daily orders for 90 days. From day 61, when the ads start, a dashed line shows the prediction without ads, and shading shows the difference."
            height={300}
            y_label="orders per day"
            x_label="day"
            x_ticks={count_ticks(90, 10)}
            series={[
              %{points: @scenario.observations, color: :ink, width: 1.5},
              %{
                points: @fast.counterfactual_mean,
                x_offset: @scenario.pre_end,
                color: :model,
                dash: true,
                width: 2.0
              }
            ]}
            bands={[
              %{
                lower: @fast.band_lower,
                upper: @fast.band_upper,
                x_offset: @scenario.pre_end,
                fill: "var(--color-model-band)"
              },
              %{
                lower: @fast.counterfactual_mean,
                upper: Enum.drop(@scenario.observations, @scenario.pre_end),
                x_offset: @scenario.pre_end,
                fill: "var(--color-lift-band)"
              }
            ]}
            vlines={[%{x: @scenario.pre_end, label: "ads start"}]}
          />
        </.figure>

        <.verdict_card
          verdict={fast_verdict(@fast)}
          tone={if @fast.significant?, do: :lift, else: :neutral}
        >
          <p>
            This is the quick answer, worked out again each time you move a slider. It takes a
            shortcut: we tell it how big the random ups and downs are. In real life nobody tells
            you that. The thorough answer below has to work it out from the orders.
          </p>
          <:stat
            label="Extra orders over 30 days"
            value={signed(@fast.cumulative.mean)}
            hint={"likely between #{signed(@fast.cumulative.lower)} and #{signed(@fast.cumulative.upper)}"}
          />
          <:stat label="Compared with no ads" value={pct(@fast.relative.mean)} />
        </.verdict_card>
      </section>

      <section class="mx-auto mt-12 max-w-4xl">
        <.section_heading eyebrow="A bit more detail" title="The thorough answer">
          This version doesn't know how big the random ups and downs are. It works that out from
          the 60 days before the ads. Then it imagines the 30 days without ads {Marketing.num_samples()} times, each time a little differently, the way real life could
          have gone. If what really happened beats nearly all of those imagined months, the ads
          probably did something.
        </.section_heading>

        <div class="flex flex-wrap items-center gap-3">
          <button
            :if={!@running}
            type="button"
            phx-click="run_mcmc"
            class="btn btn-primary font-data text-sm"
          >
            Work out the thorough answer
          </button>
          <span
            :if={@running}
            role="status"
            aria-live="polite"
            aria-busy="true"
            class="font-data motion-safe:animate-pulse text-sm text-(--color-ink-soft)"
          >
            Imagining the month without ads {Marketing.num_samples()} times…
          </span>
          <span :if={@mcmc && !@running} class="font-data text-xs text-(--color-ink-faint)">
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

        <div :if={@mcmc}>
          <.figure
            no="2"
            caption={"The same orders with the thorough prediction. The dashed line is the average of the #{@mcmc.num_samples} imagined months, and the blue shading covers 95% of them."}
            execution={@mcmc.execution}
          >
            <:legend>
              <.swatch color={:ink} label="what happened" />
              <.swatch color={:model} label="prediction without ads" dash />
              <.swatch color={:lift} label="difference" />
              <.swatch :if={@revealed} color={:truth} label="real answer without ads" />
            </:legend>
            <.line_figure
              id="marketing-mcmc"
              title="Orders per day with the thorough prediction"
              desc="Daily orders for 90 days, with the thorough prediction for the 30 days of ads, its likely range and the difference."
              height={300}
              y_label="orders per day"
              x_label="day"
              x_ticks={count_ticks(90, 10)}
              series={
                [
                  %{points: @mcmc.scenario.observations, color: :ink, width: 1.5},
                  %{
                    points: @mcmc.counterfactual_mean,
                    x_offset: @mcmc.scenario.pre_end,
                    color: :model,
                    dash: true,
                    width: 2.0
                  }
                ] ++ truth_baseline(@mcmc.scenario, @revealed)
              }
              bands={[
                %{
                  lower: @mcmc.band_lower,
                  upper: @mcmc.band_upper,
                  x_offset: @mcmc.scenario.pre_end,
                  fill: "var(--color-model-band)"
                },
                %{
                  lower: @mcmc.counterfactual_mean,
                  upper: Enum.drop(@mcmc.scenario.observations, @mcmc.scenario.pre_end),
                  x_offset: @mcmc.scenario.pre_end,
                  fill: "var(--color-lift-band)"
                }
              ]}
              vlines={[%{x: @mcmc.scenario.pre_end, label: "ads start"}]}
            />
          </.figure>

          <.figure
            no="3"
            caption={"Each imagined month gives its own answer to \"how many extra orders did the ads bring?\" This chart stacks up all #{@mcmc.num_samples} answers. A narrow pile means BstsNx is sure. A wide one means it isn't."}
            execution={@mcmc.execution}
          >
            <:legend>
              <.swatch color={:model} label="number of imagined months" />
              <.swatch :if={@revealed} color={:truth} label="real answer" dash />
            </:legend>
            <.histogram
              id="marketing-posterior"
              title="Extra orders from the ads, in each imagined month"
              desc="A bar chart of how many imagined months gave each number of extra orders, with markers for no effect and, once shown, the real answer."
              x_label="extra orders over 30 days"
              values={@mcmc.cumulative_draws}
              bins={24}
              vlines={histogram_vlines(@mcmc, @revealed)}
            />
          </.figure>

          <div class="grid gap-4 sm:grid-cols-[1fr_minmax(240px,0.8fr)]">
            <.verdict_card
              verdict={mcmc_verdict(@mcmc)}
              tone={if @mcmc.significant?, do: :lift, else: :neutral}
            >
              <:stat
                label="Extra orders over 30 days"
                value={signed(@mcmc.effect.cumulative)}
                hint={"likely between #{signed(@mcmc.effect.cumulative_lower)} and #{signed(@mcmc.effect.cumulative_upper)}"}
              />
              <:stat
                label="Compared with no ads"
                value={pct(@mcmc.effect.relative)}
                hint={"likely between #{pct(@mcmc.relative_lower)} and #{pct(@mcmc.relative_upper)}"}
              />
              <:stat label="Extra orders per day" value={signed(@mcmc.effect.per_period)} />
            </.verdict_card>

            <.reveal_truth
              revealed={@revealed}
              truth={truth_line(@mcmc.scenario)}
              grade={grade_line(@mcmc)}
            />
          </div>
        </div>

        <p :if={!@mcmc && !@running} class="report-prose mt-4 text-sm text-(--color-ink-soft)">
          You can see the real answer once BstsNx has given its thorough one.
        </p>

        <.expert_terms>
          <:term name="Conversion">
            Something you want visitors to do. Here, placing an order.
          </:term>
          <:term name="Lift, or incrementality">
            The extra orders that would not have happened without the ads.
          </:term>
          <:term name="Counterfactual">What would have happened without the ads.</:term>
          <:term name="Posterior distribution">
            The pile of answers in Chart 3: every answer BstsNx still thinks is possible, with the
            likelier ones appearing more often.
          </:term>
          <:term name="95% credible interval">The likely range.</:term>
          <:term name="Kalman filter">The quick method.</:term>
          <:term name="Markov chain Monte Carlo (MCMC)">The thorough method.</:term>
        </.expert_terms>

        <.under_the_hood code={Marketing.code_snippet()} />
      </section>

      <section class="mx-auto mt-12 max-w-4xl">
        <div class="grid gap-4 md:grid-cols-3">
          <.cross_link
            navigate={~p"/demos/policy"}
            eyebrow="Example: a town's roads"
            title="Did the lower speed limit prevent crashes?"
          >
            The same method, looking for a drop instead of a rise.
          </.cross_link>
          <.cross_link
            navigate={~p"/engine/counterfactual"}
            eyebrow="How it works, step 6"
            title="Predicting what would have happened"
          >
            See the imagined months drawn one by one.
          </.cross_link>
          <.cross_link
            navigate={~p"/speed"}
            eyebrow="Speed"
            title="The quick way and the thorough way"
          >
            How much longer the thorough answer takes, and what you get for it.
          </.cross_link>
        </div>
      </section>
    </Layouts.app>
    """
  end

  defp fast_verdict(%{significant?: true, cumulative: cum}) do
    "Quick answer: the ads probably made a difference, about #{signed(cum.mean)} orders."
  end

  defp fast_verdict(%{significant?: false}) do
    "Quick answer: can't tell. This could easily be luck."
  end

  defp mcmc_verdict(%{significant?: true, effect: %{cumulative: cum}}) when cum >= 0 do
    "Yes, the ads probably worked. They brought in about #{fmt(cum)} extra orders."
  end

  defp mcmc_verdict(%{significant?: true, effect: %{cumulative: cum}}) do
    "Orders went down, not up: about #{fmt(-cum)} fewer than predicted."
  end

  defp mcmc_verdict(_mcmc) do
    "Can't tell. This could easily be luck."
  end

  # Orders without the ads, as we made them up. Drawn only after the reveal,
  # in the real-answer color.
  defp truth_baseline(_scenario, false), do: []

  defp truth_baseline(scenario, true) do
    [
      %{
        points: List.duplicate(scenario.truth.baseline, scenario.truth.post_days),
        x_offset: scenario.pre_end,
        color: :truth,
        width: 2.0
      }
    ]
  end

  defp histogram_vlines(mcmc, revealed) do
    zero = %{x: 0.0, label: "no effect", color: :ink}
    truth = %{x: mcmc.scenario.truth.cumulative_lift, label: "real answer", color: :truth}

    if revealed, do: [zero, truth], else: [zero]
  end

  defp truth_line(%{truth: %{lift_per_day: lift}}) when lift == 0.0 do
    "The ads did nothing. Any difference you see is luck."
  end

  defp truth_line(%{truth: truth}) do
    "The ads brought in #{trunc(truth.lift_per_day)} extra orders a day from day 61. Over #{truth.post_days} days, that is #{fmt(truth.cumulative_lift)} orders."
  end

  defp grade_line(mcmc) do
    truth = mcmc.scenario.truth.cumulative_lift
    %{cumulative_lower: lo, cumulative_upper: hi} = mcmc.effect

    if truth >= lo and truth <= hi do
      "BstsNx got it right: the real answer is inside its likely range."
    else
      "BstsNx missed this time: the real answer is outside its likely range. " <>
        "That should happen about 1 time in 20."
    end
  end
end
