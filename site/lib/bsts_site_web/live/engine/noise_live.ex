defmodule BstsSiteWeb.Engine.NoiseLive do
  @moduledoc """
  Engine chapter 1: the four-walks quiz. Three series are pure accumulated
  noise; one carries a planted shift. Eyes guess, then the filter grades
  all four with cumulative-effect intervals.
  """
  use BstsSiteWeb, :live_view

  import BstsSite.Format

  alias BstsSite.Demos.NoiseQuiz
  alias BstsSite.Demos.DefaultCache

  @impl true
  def mount(_params, _session, socket) do
    batch = DefaultCache.get({:noise_batch, 0}, fn -> NoiseQuiz.batch(0) end)

    {:ok,
     socket
     |> assign(page_title: "Can you tell a real change from luck?")
     |> assign(batch: batch, counter: 0, guess: nil, revealed: false)}
  end

  @impl true
  def handle_event("guess", %{"walk" => walk}, socket) do
    if socket.assigns.guess do
      {:noreply, socket}
    else
      {:noreply, assign(socket, guess: parse_walk(walk))}
    end
  end

  def handle_event("regenerate", _params, socket) do
    counter = socket.assigns.counter + 1

    {:noreply,
     assign(socket,
       counter: counter,
       batch: NoiseQuiz.batch(counter),
       guess: nil,
       revealed: false
     )}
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
          eyebrow="How it works, step 1"
          title="Can you tell a real change from luck?"
        >
          Each of these four lines starts at zero and takes {NoiseQuiz.n()} steps. Every step goes
          up or down by a random amount, like a coin toss. Nothing is behind it. But one line is
          different: from step {NoiseQuiz.half()} on, we pushed it up by {fmt(NoiseQuiz.shift())}. Click the line you think we pushed.
        </.section_heading>

        <div class="flex flex-wrap items-center gap-3">
          <button
            type="button"
            phx-click="regenerate"
            class="btn btn-sm btn-outline font-data text-xs"
          >
            Give me four new lines
          </button>
          <span class="font-data text-xs text-(--color-ink-faint)">
            Round {@counter + 1}
          </span>
        </div>

        <div class="grid gap-x-4 sm:grid-cols-2">
          <.figure
            :for={{walk, i} <- Enum.with_index(@batch.walks)}
            no={"#{i + 1}"}
            caption={walk_caption(i, @guess, @batch)}
          >
            <:legend :if={@guess}>
              <.swatch color={:model} label="prediction from the first half" dash />
            </:legend>
            <button
              type="button"
              id={"walk-#{i}"}
              phx-click="guess"
              phx-value-walk={i}
              disabled={@guess != nil}
              aria-label={"Choose line #{Enum.at(@batch.labels, i)}"}
              class={[
                "block w-full rounded-sm transition-shadow disabled:opacity-100",
                @guess == nil && "cursor-pointer hover:ring-2 hover:ring-(--color-model)",
                @guess != nil && i == @batch.planted && "ring-2 ring-(--color-truth)",
                @guess != nil && i == @guess && i != @batch.planted &&
                  "ring-2 ring-(--color-warning)"
              ]}
            >
              <.line_figure
                id={"walk-chart-#{i}"}
                title={"Line #{Enum.at(@batch.labels, i)}"}
                desc="One of the four lines in the quiz. After you choose, it also shows the prediction made from the first half and its likely range."
                x_label="step"
                height={210}
                width={440}
                series={walk_series(walk, Enum.at(@batch.verdicts, i), @guess)}
                bands={walk_bands(Enum.at(@batch.verdicts, i), @guess)}
                vlines={[%{x: NoiseQuiz.half()}]}
              />
            </button>
          </.figure>
        </div>

        <p :if={@guess == nil} class="report-prose mt-1 text-sm text-(--color-ink-soft)">
          A hint: check the numbers on the left. Each chart is stretched to fill its box, so a small wobble can look like a big climb.
        </p>

        <section :if={@guess != nil}>
          <.figure
            no="5"
            caption="How far each line ended up above or below its prediction, added up over the second half. The thin black line is the likely range. If the range includes zero, the wandering could just be luck."
            execution={@batch.execution}
          >
            <:legend>
              <.swatch color={:lift} label="total difference from the prediction" />
            </:legend>
            <.bar_figure
              id="quiz-verdict-bars"
              title="Difference from the prediction for each line"
              desc="One bar for each of the four lines, showing its total difference from the prediction over the second half and its likely range."
              height={220}
              items={verdict_items(@batch)}
            />
          </.figure>

          <p class="report-prose -mt-3 mb-4 px-1 text-xs text-(--color-ink-faint)">
            Two things made this easier for BstsNx. We told it how big the random steps usually are,
            which in real life it has to work out (that is step 4). And about 1 time in 20, a line
            that is pure luck would fool it, so we picked rounds where that didn't happen.
            <.link
              navigate={~p"/trust/calibration"}
              class="underline underline-offset-2"
            >See how it does when nobody picks.</.link>
          </p>

          <div class="grid gap-4 sm:grid-cols-[1fr_minmax(240px,0.8fr)]">
            <.verdict_card verdict={verdict_line(@guess, @batch)} tone={verdict_tone(@guess, @batch)}>
              BstsNx looked at the first half of each line and predicted the second half. Then it
              asked: did the line move further from the prediction than random steps usually would?
              <:stat
                label={"Line #{Enum.at(@batch.labels, @batch.planted)} (the one we pushed)"}
                value={signed(planted_verdict(@batch).mean)}
                hint={ci_hint(planted_verdict(@batch))}
              />
              <:stat
                :if={@guess != @batch.planted}
                label={"Line #{Enum.at(@batch.labels, @guess)} (your choice)"}
                value={signed(guess_verdict(@guess, @batch).mean)}
                hint={ci_hint(guess_verdict(@guess, @batch))}
              />
            </.verdict_card>

            <.reveal_truth
              revealed={@revealed}
              truth={"We pushed line #{Enum.at(@batch.labels, @batch.planted)}. From step #{@batch.truth.start} the push grew quickly to +#{fmt(@batch.truth.shift)}. Added up over the second half, that is #{signed(@batch.truth.cumulative)}."}
              grade={grade_line(@batch)}
            />
          </div>
        </section>

        <p class="report-prose mt-6 text-sm text-(--color-ink-soft)">
          This is why BstsNx exists. Pure luck makes lines that climb, fall and turn, and people see
          a story in every one of them. Sales, visitors and prices wander in the same way. So
          before you ask "what caused this?", ask "would it have wandered this far anyway?"
        </p>

        <.expert_terms>
          <:term name="Noise">Random ups and downs with no cause behind them.</:term>
          <:term name="Random walk">
            A line where each step goes up or down by a random amount from wherever it was.
          </:term>
          <:term name="Statistically significant">
            Further from the prediction than luck would usually take it: the likely range doesn't
            include zero.
          </:term>
          <:term name="False positive">Luck that gets mistaken for a real change.</:term>
        </.expert_terms>

        <.under_the_hood code={NoiseQuiz.code_snippet()} />

        <div class="mt-8 grid gap-4 md:grid-cols-3">
          <.cross_link
            navigate={~p"/engine/kalman"}
            eyebrow="Next: step 2"
            title="Finding the real value behind shaky measurements"
          >
            How BstsNx keeps track of a value it can't see clearly.
          </.cross_link>
          <.cross_link
            navigate={~p"/engine/gibbs"}
            eyebrow="How it works, step 4"
            title="Working out how random the data is"
          >
            Here we told BstsNx how big the random steps are. This is how it finds out by itself.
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

  # Before the guess the charts show only the lines; afterwards each gets the
  # prediction and its likely range overlaid.
  defp walk_series(walk, _verdict, nil), do: [%{points: walk, color: :ink, width: 1.3}]

  defp walk_series(walk, verdict, _guess) do
    [
      %{points: walk, color: :ink, width: 1.3},
      %{
        points: verdict.baseline,
        x_offset: NoiseQuiz.half(),
        color: :model,
        dash: true,
        width: 1.6
      }
    ]
  end

  defp walk_bands(_verdict, nil), do: []

  defp walk_bands(verdict, _guess) do
    [
      %{
        lower: verdict.band_lower,
        upper: verdict.band_upper,
        x_offset: NoiseQuiz.half(),
        fill: "var(--color-model-band)"
      }
    ]
  end

  defp parse_walk(walk) when is_binary(walk) do
    case Integer.parse(walk) do
      {n, _} -> n |> max(0) |> min(3)
      :error -> nil
    end
  end

  defp parse_walk(walk) when is_integer(walk), do: walk |> max(0) |> min(3)
  defp parse_walk(_), do: nil

  defp walk_caption(i, nil, batch) do
    "Line #{Enum.at(batch.labels, i)}."
  end

  defp walk_caption(i, guess, batch) do
    label = Enum.at(batch.labels, i)

    cond do
      i == batch.planted -> "Line #{label}: this is the one we pushed."
      i == guess -> "Line #{label}: your choice. Pure luck."
      true -> "Line #{label}: pure luck."
    end
  end

  defp verdict_items(batch) do
    Enum.with_index(batch.verdicts, fn v, i ->
      suffix = if i == batch.planted, do: " (pushed)", else: ""

      %{
        label: "Line #{Enum.at(batch.labels, i)}#{suffix}",
        value: v.mean,
        lower: v.lower,
        upper: v.upper,
        color: :lift
      }
    end)
  end

  defp planted_verdict(batch), do: Enum.at(batch.verdicts, batch.planted)
  defp guess_verdict(guess, batch), do: Enum.at(batch.verdicts, guess)

  @doc """
  The verdict headline. Honest about a batch that exhausted its vetting
  attempts (`clean?: false`, see `BstsSite.Demos.NoiseQuiz.batch/1`):
  neither guess branch's claim ("BstsNx agrees", "the only one that luck
  can't easily explain") is guaranteed true off a non-clean set, so neither
  is rendered. Public so its behavior on a non-clean batch is unit-tested
  directly (see `shapes_test.exs`).
  """
  def verdict_line(_guess, %{clean?: false}) do
    "This round was too close to call. Try four new lines."
  end

  def verdict_line(guess, batch) do
    planted_label = Enum.at(batch.labels, batch.planted)

    if guess == batch.planted do
      "You got it, and BstsNx agrees: line #{planted_label}."
    else
      "You chose line #{Enum.at(batch.labels, guess)}. BstsNx says line #{planted_label}, the only one that luck can't easily explain."
    end
  end

  @doc "Card tone paired with `verdict_line/2`, neutral whenever the batch isn't clean."
  def verdict_tone(_guess, %{clean?: false}), do: :neutral
  def verdict_tone(guess, batch), do: if(guess == batch.planted, do: :truth, else: :neutral)

  defp grade_line(batch) do
    truth = batch.truth.cumulative
    v = planted_verdict(batch)

    if truth >= v.lower and truth <= v.upper do
      "BstsNx got it right: #{signed(truth)} is inside its likely range of #{signed(v.lower)} to #{signed(v.upper)}."
    else
      "BstsNx found the right line but not the right amount: #{signed(truth)} is outside its likely range of #{signed(v.lower)} to #{signed(v.upper)}."
    end
  end

  defp ci_hint(v), do: "likely between #{signed(v.lower)} and #{signed(v.upper)}"
end
