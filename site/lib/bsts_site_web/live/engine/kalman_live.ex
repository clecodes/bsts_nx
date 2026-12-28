defmodule BstsSiteWeb.Engine.KalmanLive do
  @moduledoc """
  Engine chapter 2: one noisy series, two trust knobs (Q and R), and the
  eager Kalman filter re-run on every slider drag.
  """
  use BstsSiteWeb, :live_view

  import BstsSite.Format

  alias BstsSite.Demos.KalmanTuner
  alias BstsSite.Demos.DefaultCache

  @impl true
  def mount(_params, _session, socket) do
    demo =
      DefaultCache.get(:kalman, fn ->
        KalmanTuner.run(KalmanTuner.default_q_idx(), KalmanTuner.default_r_idx())
      end)

    {:ok,
     socket
     |> assign(page_title: "Finding the real value behind shaky measurements")
     |> assign(demo: demo, form: tuning_form(demo), revealed: false)}
  end

  @impl true
  def handle_event("tune", %{"q_idx" => q_idx, "r_idx" => r_idx}, socket) do
    demo = KalmanTuner.run(q_idx, r_idx)
    {:noreply, assign(socket, demo: demo, form: tuning_form(demo))}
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
          eyebrow="How it works, step 2"
          title="Finding the real value behind shaky measurements"
        >
          A cheap thermometer hangs in a greenhouse and takes a reading every 15 minutes for a day.
          Each reading is a little wrong. When it jumps by two degrees, did the greenhouse get
          warmer, or did the thermometer slip? BstsNx makes a guess, looks at the next reading, and
          moves its guess part of the way towards it. How far it moves depends on two things, and
          the sliders control both.
        </.section_heading>

        <.form
          for={@form}
          id="kalman-tune-form"
          phx-change="tune"
          class="mt-5 grid gap-x-10 gap-y-3 sm:grid-cols-2"
        >
          <.param_slider
            name="q_idx"
            label="How fast the real temperature can change"
            min={0}
            max={KalmanTuner.max_idx()}
            value={@demo.q_idx}
            display={"about ±#{degrees(@demo.q)} °C between readings"}
          />
          <.param_slider
            name="r_idx"
            label="How shaky the thermometer is"
            min={0}
            max={KalmanTuner.max_idx()}
            value={@demo.r_idx}
            display={"readings off by about ±#{degrees(@demo.r)} °C"}
          />
        </.form>

        <.figure
          no="1"
          caption="The greenhouse temperature over one day. The thin black line is what the thermometer said. The solid blue line is BstsNx's best guess at the real temperature, with its likely range shaded. The dashed line is what it expected before it saw each reading."
          execution={@demo.execution}
        >
          <:legend>
            <.swatch color={:ink} label="thermometer readings" />
            <.swatch color={:model} label="best guess" />
            <.swatch color={:model} label="expected before each reading" dash />
          </:legend>
          <.line_figure
            id="kalman-chart"
            title="Greenhouse temperature over one day"
            desc="Thermometer readings with the best guess at the real temperature, its likely range, and what was expected before each reading."
            height={330}
            y_label="temperature in °C"
            x_ticks={day_ticks()}
            series={[
              %{points: @demo.observations, color: :ink, width: 1.3},
              %{points: @demo.pred_means, color: :model, dash: true, width: 1.5},
              %{points: @demo.filt_means, color: :model, width: 2.1}
            ]}
            bands={[
              %{
                lower: @demo.band_lower,
                upper: @demo.band_upper,
                fill: "var(--color-model-band)"
              }
            ]}
          />
        </.figure>

        <div class="grid gap-4 sm:grid-cols-[1fr_minmax(240px,0.8fr)]">
          <.verdict_card verdict={verdict_line(@demo)} tone={verdict_tone(@demo)}>
            How do you know which settings are best? Don't ask how close the solid line is to the
            readings. You could make that perfect by copying every reading, mistakes included. Ask
            how well BstsNx predicts the next reading before it sees it. That can't be faked.
            <:stat
              label="Usual miss when predicting the next reading"
              value={"#{fmt2(@demo.mae_pred)} °C"}
              hint="lower is better"
            />
          </.verdict_card>

          <.reveal_truth
            revealed={@revealed}
            truth={"The real temperature changed by about ±#{degrees(KalmanTuner.q_true())} °C between readings, and the thermometer was off by about ±#{degrees(KalmanTuner.r_true())} °C. The sliders started on those settings."}
            grade={grade_line(@demo)}
          />
        </div>

        <.expert_terms>
          <:term name="Kalman filter">
            The method on this page: predict, look at the new reading, adjust. Phones use it to
            steady your position on a map.
          </:term>
          <:term name="Signal and noise">
            The real temperature, and the thermometer's random mistakes.
          </:term>
          <:term name="Process variance (Q)">
            How fast the real value can change, as a squared number. It is {fmt_g(@demo.q)} now.
          </:term>
          <:term name="Observation variance (R)">
            How shaky the readings are, as a squared number. It is {fmt_g(@demo.r)} now.
          </:term>
          <:term name="Mean absolute error">
            The usual miss. For the solid line, which has already seen each reading, it is {fmt2(
              @demo.mae_filt
            )}.
          </:term>
        </.expert_terms>

        <.under_the_hood code={KalmanTuner.code_snippet()} />

        <div class="mt-8 grid gap-4 md:grid-cols-3">
          <.cross_link
            navigate={~p"/engine/noise"}
            eyebrow="Back: step 1"
            title="Can you tell a real change from luck?"
          >
            The quiz: which of four wandering lines was really pushed?
          </.cross_link>
          <.cross_link
            navigate={~p"/engine/smoother"}
            eyebrow="Next: step 3"
            title="Looking back makes it more accurate"
          >
            Here BstsNx only knows the past. What if you let it see the whole day?
          </.cross_link>
          <.cross_link
            navigate={~p"/speed"}
            eyebrow="Speed"
            title="The quick way and the thorough way"
          >
            This simple method is what makes the quick way quick.
          </.cross_link>
        </div>
      </div>
    </Layouts.app>
    """
  end

  defp verdict_line(%{regime: :trusts_data}) do
    "It believes every reading, so it copies the thermometer's mistakes."
  end

  defp verdict_line(%{regime: :trusts_model}) do
    "It hardly believes the readings, so it notices real changes too late."
  end

  defp verdict_line(_demo) do
    "A good balance: it follows real changes and ignores most of the mistakes."
  end

  defp verdict_tone(%{regime: :balanced}), do: :neutral
  defp verdict_tone(_demo), do: :warning

  defp grade_line(demo) do
    if demo.q == KalmanTuner.q_true() and demo.r == KalmanTuner.r_true() do
      "You are on the real settings right now, and the usual miss is #{fmt2(demo.mae_pred)} °C. Moving both sliders together changes it very little. What matters most is how one compares with the other."
    else
      "Move the sliders back to those settings and watch the usual miss, which is #{fmt2(demo.mae_pred)} °C now."
    end
  end

  defp fmt_g(v) when is_number(v) do
    if v >= 1.0 do
      :erlang.float_to_binary(v * 1.0, decimals: 0)
    else
      :erlang.float_to_binary(v * 1.0, decimals: 2)
    end
  end

  # The sliders hold variances (squared degrees). Their square roots are the
  # typical sizes, in degrees.
  defp degrees(variance), do: fmt1(:math.sqrt(variance))

  # 96 readings, one every 15 minutes, from midnight.
  defp day_ticks do
    [{0, "midnight"}, {24, "6 am"}, {48, "noon"}, {72, "6 pm"}]
  end

  defp tuning_form(demo) do
    to_form(%{"q_idx" => demo.q_idx, "r_idx" => demo.r_idx}, as: :tune)
  end
end
