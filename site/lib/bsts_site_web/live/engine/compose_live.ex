defmodule BstsSiteWeb.Engine.ComposeLive do
  @moduledoc """
  How it works, step 5: building a model from parts. Toggle components on and off and
  watch `Components.compose_specs/2` assemble the block-diagonal transition
  matrix live. No sampling runs on this page; composition is instant.
  """
  use BstsSiteWeb, :live_view

  alias BstsSite.Demos.Compose

  @impl true
  def mount(_params, _session, socket) do
    # Opens on the model behind the front page: a trend plus a weekly rhythm.
    demo =
      BstsSite.Demos.DefaultCache.get(:compose, fn ->
        Compose.build(:local_linear_trend, 7, :none)
      end)

    {:ok,
     socket
     |> assign(page_title: "Building a model from simple parts")
     |> assign(demo: demo)}
  end

  @impl true
  def handle_event("configure", %{"group" => group, "choice" => choice}, socket) do
    demo = socket.assigns.demo

    {trend, seasonal, regression} =
      case group do
        "trend" -> {Compose.parse_choice("trend", choice), demo.seasonal, demo.regression}
        "seasonal" -> {demo.trend, Compose.parse_choice("seasonal", choice), demo.regression}
        "regression" -> {demo.trend, demo.seasonal, Compose.parse_choice("regression", choice)}
        _other -> {demo.trend, demo.seasonal, demo.regression}
      end

    {:noreply, assign(socket, demo: Compose.build(trend, seasonal, regression))}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} track={:engine}>
      <div class="mx-auto max-w-4xl">
        <.mantra active={:decompose} class="mb-4" />
        <.section_heading
          level={1}
          eyebrow="How it works, step 5"
          title="Building a model from simple parts"
        >
          The coffee shop on the front page was slowly getting busier, and it was always quiet at
          weekends. Those are two separate patterns, and BstsNx learned each one on its own. A model
          is just the list of patterns you tell it to look for. Pick the parts that fit your
          numbers, and BstsNx adds them together. This page starts with the coffee shop's model.
        </.section_heading>

        <div class="mt-6 grid gap-4 sm:grid-cols-3">
          <.chip_group label="How does it change over time?">
            <.chip
              group="trend"
              choice="local_level"
              active={@demo.trend == :local_level}
              label="no steady direction"
            />
            <.chip
              group="trend"
              choice="local_linear_trend"
              active={@demo.trend == :local_linear_trend}
              label="slow growth or decline"
            />
          </.chip_group>

          <.chip_group label="Does a pattern repeat?">
            <.chip group="seasonal" choice="none" active={@demo.seasonal == :none} label="none" />
            <.chip
              group="seasonal"
              choice="4"
              active={@demo.seasonal == 4}
              label="every 4 days"
            />
            <.chip
              group="seasonal"
              choice="7"
              active={@demo.seasonal == 7}
              label="every 7 days (weekly)"
            />
          </.chip_group>

          <.chip_group label="Does anything outside affect it?">
            <.chip group="regression" choice="none" active={@demo.regression == :none} label="none" />
            <.chip
              group="regression"
              choice="two_controls"
              active={@demo.regression == :two_controls}
              label="two things (say, weather and holidays)"
            />
          </.chip_group>
        </div>

        <.figure no="1" caption={figure_caption(@demo)} execution={@demo.execution}>
          <:legend>
            <.swatch color={:model} label="a rule that is switched on" />
            <.swatch color={:lift} label="one part of the model" />
          </:legend>
          <.matrix_grid
            id="compose-f"
            title="The model as a grid of rules"
            desc="A grid of squares. Colored squares are rules that carry today's values into tomorrow. An outline is drawn around the rules that belong to each part."
            matrix={@demo.f_matrix}
            blocks={@demo.blocks}
          />
        </.figure>

        <div class="grid gap-4 sm:grid-cols-[1fr_minmax(240px,0.9fr)]">
          <.verdict_card verdict={verdict_line(@demo)} tone={:neutral}>
            For each part, BstsNx also has to work out how quickly it can change (step 4 shows
            how). Here that means: {Enum.join(@demo.variance_labels, ", ")}. It also works out how
            big the leftover random ups and downs are.
            <:stat label="Numbers it keeps track of" value={"#{@demo.state_dim}"} />
            <:stat label="Amounts of randomness to work out" value={"#{@demo.q_count + 1}"} />
          </.verdict_card>

          <div class="rounded-md border border-(--color-grid) bg-(--color-paper-raised) p-4 text-sm text-(--color-ink-soft)">
            <div class="font-data text-[0.65rem] uppercase tracking-wider text-(--color-ink-faint)">
              From the parts to one number
            </div>
            <p class="report-prose mt-2">
              <span :if={!@demo.time_varying_h?}>
                To predict a day, BstsNx takes the current level{if @demo.seasonal != :none,
                  do: " and adds today's place in the repeating pattern"}.
              </span>
              <span :if={@demo.time_varying_h?}>
                To predict a day, BstsNx takes the current level{if @demo.seasonal != :none,
                  do: ", adds today's place in the repeating pattern,"} and adds the effect of the
                two outside things, using that day's own values for them.
              </span>
            </p>
          </div>
        </div>

        <.section_heading class="mt-12" eyebrow="A bit more detail" title="How to read the grid">
          BstsNx keeps a short list of numbers about today, such as the level and how fast it is
          growing. Each row of the grid is a rule for one number tomorrow. The colored squares in
          that row show which of today's numbers it is made from. The outlined blocks never overlap,
          because each part follows its own rules and doesn't affect the others.
        </.section_heading>

        <.expert_terms>
          <:term name="State-space model">A model built this way.</:term>
          <:term name="State">The list of numbers BstsNx keeps track of.</:term>
          <:term name="Transition matrix (F)">The grid in Chart 1.</:term>
          <:term name="Observation matrix (H)">
            The rule for turning the state into one predicted number{if @demo.time_varying_h?,
              do: ". Here it has #{@demo.h_steps} rows, one for each day"}.
          </:term>
          <:term name="Local level, local linear trend">
            "No steady direction" and "slow growth or decline".
          </:term>
          <:term name="Seasonality">A pattern that repeats, not only over a year.</:term>
          <:term name="Regression">The part for outside influences.</:term>
        </.expert_terms>

        <.under_the_hood code={Compose.code_snippet(@demo)} />

        <section class="mt-10">
          <p class="report-prose mt-4 text-sm text-(--color-ink-soft)">
            A note for programmers: putting a model together is instant, but the thorough method can
            take minutes on a model with a repeating pattern. That is why this page builds the model
            and stops there.
          </p>
        </section>

        <div class="mt-8 grid gap-4 md:grid-cols-3">
          <.cross_link
            navigate={~p"/engine/gibbs"}
            eyebrow="Back: step 4"
            title="Working out how random the data is"
          >
            How BstsNx learns how quickly each part can change.
          </.cross_link>
          <.cross_link
            navigate={~p"/engine/counterfactual"}
            eyebrow="Next: step 6"
            title="Predicting what would have happened"
          >
            Put the model to work.
          </.cross_link>
          <.cross_link
            navigate={~p"/speed"}
            eyebrow="Speed"
            title="The quick way and the thorough way"
          >
            What is instant, what takes seconds and what takes minutes.
          </.cross_link>
        </div>
      </div>
    </Layouts.app>
    """
  end

  attr(:label, :string, required: true)
  slot(:inner_block, required: true)

  defp chip_group(assigns) do
    ~H"""
    <div>
      <div class="font-data text-[0.7rem] uppercase tracking-wider text-(--color-ink-soft)">
        {@label}
      </div>
      <div class="mt-2 flex flex-wrap gap-2">
        {render_slot(@inner_block)}
      </div>
    </div>
    """
  end

  attr(:group, :string, required: true)
  attr(:choice, :string, required: true)
  attr(:active, :boolean, required: true)
  attr(:label, :string, required: true)
  attr(:hint, :string, default: nil)

  defp chip(assigns) do
    ~H"""
    <button
      type="button"
      phx-click="configure"
      phx-value-group={@group}
      phx-value-choice={@choice}
      aria-pressed={to_string(@active)}
      class={[
        "touch-target rounded-full border px-3 py-1 font-data text-xs transition-colors",
        @active && "border-(--color-ink) bg-(--color-ink) text-(--color-paper)",
        !@active &&
          "border-(--color-grid) bg-(--color-paper-raised) text-(--color-ink-soft) hover:border-(--color-ink)"
      ]}
    >
      {@label}<span :if={@hint} class="opacity-60"> · {@hint}</span>
    </button>
    """
  end

  defp figure_caption(demo) do
    blocks = Enum.map_join(demo.blocks, ", then ", & &1.label)

    "Your model as a grid. Each colored square is a rule for getting from today to tomorrow. " <>
      "The outlined parts, from top left to bottom right: #{blocks}."
  end

  defp verdict_line(demo) do
    case length(demo.blocks) do
      1 ->
        "Your model has one part."

      parts ->
        "Your model has #{parts} parts, added together."
    end
  end
end
