defmodule BstsSiteWeb.Demos.TvLive do
  @moduledoc """
  Which TV spots earned their airtime? Overlapping-credit attribution on
  the Operational fast lane, re-run on every slider drag.
  """
  use BstsSiteWeb, :live_view

  import BstsSite.Format

  alias BstsSite.Demos.Tv
  alias BstsSite.Demos.DefaultCache

  @impl true
  def mount(_params, _session, socket) do
    %{prepared: prepared, demo: demo} =
      DefaultCache.get(:tv, fn ->
        prepared = Tv.prepare()
        d = Tv.defaults()
        %{prepared: prepared, demo: Tv.run(prepared, d.start_a, d.start_b, d.start_c, d.strength)}
      end)

    {:ok,
     socket
     |> assign(page_title: "Which TV ad brought in the most visitors?")
     |> assign(prepared: prepared, demo: demo, revealed: false)}
  end

  @impl true
  def handle_event(
        "adjust",
        %{"start_a" => a, "start_b" => b, "start_c" => c, "strength" => s},
        socket
      ) do
    demo = Tv.run(socket.assigns.prepared, a, b, c, s)
    {:noreply, assign(socket, demo: demo)}
  end

  def handle_event("reveal_truth", _params, socket) do
    {:noreply, assign(socket, revealed: true)}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} track={:questions}>
      <div class="mx-auto max-w-4xl">
        <.section_heading
          level={1}
          eyebrow="Example: three TV ads"
          title="Which TV ad brought in the most visitors?"
        >
          A company airs three TV ads on Thursday and Friday. After each one, people look up its
          website for a few hours, then lose interest. BstsNx looks at the four quiet days before,
          predicts Thursday and Friday without any ads, and measures the extra visitors. Then it
          shares out the credit. The hard part is when two ads air close together, because nobody
          can see which one a visitor came from. We made up the visits, so we know the real answer.
        </.section_heading>

        <form
          id="tv-adjust-form"
          phx-change="adjust"
          class="mt-5 grid gap-x-10 gap-y-3 sm:grid-cols-2"
        >
          <.param_slider
            :for={{spot, name} <- Enum.zip(@demo.spots, ~w(start_a start_b start_c))}
            name={name}
            label={"#{spot.id} airs"}
            min={Tv.start_range().first}
            max={Tv.start_range().last}
            value={spot.window_start}
            display={day_and_time(spot.window_start, Tv.days())}
          />
          <.param_slider
            name="strength"
            label="How well the ads work (B is 70% as strong as A, C is 40%)"
            min={Tv.strength_range().first}
            max={Tv.strength_range().last}
            value={@demo.strength}
            display={"Ad A: +#{@demo.strength} visits in its first hour"}
          />
        </form>

        <.figure
          no="1"
          caption={"When each ad airs. The bar covers the #{Tv.window_hours()} hours after it starts, when it could still be bringing people in. Where bars overlap, a visitor could have come from either ad."}
          execution={@demo.execution}
        >
          <:legend>
            <.swatch color={:model} label={"the #{Tv.window_hours()} hours after an ad airs"} />
          </:legend>
          <.gantt
            id="tv-windows"
            title="When each ad airs"
            desc="A timeline of Thursday and Friday. Each bar shows the 8 hours after one ad airs. Overlapping bars share credit."
            domain={{0, Tv.post_hours()}}
            x_ticks={[{0, "Thu"}, {12, "Thu noon"}, {24, "Fri"}, {36, "Fri noon"}, {48, "Sat"}]}
            height={130}
            rows={
              for spot <- @demo.spots do
                %{id: spot.id, start: spot.window_start, stop: spot.window_end, color: :model}
              end
            }
          />
        </.figure>

        <p class="report-prose text-sm text-(--color-ink-soft)">
          {overlap_note(@demo.overlap_groups)}
        </p>

        <.figure
          no="2"
          caption="Visits to the website each hour. The dashed blue line is the prediction without any ads, made only from the four days before them, and the blue shading shows how far off it could easily be. The pink shading is the difference. The lines marked A, B and C show when each ad airs."
          execution={@demo.execution}
        >
          <:legend>
            <.swatch color={:ink} label="what happened" />
            <.swatch color={:model} label="prediction without ads" dash />
            <.swatch color={:lift} label="difference" />
            <.swatch :if={@revealed} color={:truth} label="real effect of the ads" />
          </:legend>
          <.line_figure
            id="tv-traffic"
            title="Visits per hour, with and without the ads"
            desc="Hourly visits from Sunday to Friday. On Thursday and Friday a dashed line shows the prediction without ads, shading shows the difference, and markers show when each ad airs."
            height={320}
            y_label="visits per hour"
            x_ticks={Enum.with_index(~w(Sun Mon Tue Wed Thu Fri), &{24 * &2, &1})}
            series={
              [
                %{points: @demo.observations, color: :ink, width: 1.5},
                %{
                  points: @demo.counterfactual_mean,
                  x_offset: Tv.pre_end(),
                  color: :model,
                  dash: true,
                  width: 2.0
                }
              ] ++
                if @revealed do
                  [%{points: @demo.truth_path, x_offset: Tv.pre_end(), color: :truth, width: 1.75}]
                else
                  []
                end
            }
            bands={[
              %{
                lower: @demo.band_lower,
                upper: @demo.band_upper,
                x_offset: Tv.pre_end(),
                fill: "var(--color-model-band)"
              },
              %{
                lower: @demo.counterfactual_mean,
                upper: Enum.drop(@demo.observations, Tv.pre_end()),
                x_offset: Tv.pre_end(),
                fill: "var(--color-lift-band)"
              }
            ]}
            vlines={
              [%{x: Tv.pre_end()}] ++
                for spot <- @demo.spots do
                  %{x: Tv.pre_end() + spot.window_start, label: spot.short}
                end
            }
          />
        </.figure>

        <.figure
          no="3"
          caption={"Extra visits from each ad. The thin black line is the likely range. The three add up to #{fmt(@demo.attributed_sum)}, and the extra visits measured in Chart 2 while the ads could be working add up to #{fmt(@demo.union_lift)}, so no visitor is counted twice."}
          execution={@demo.execution}
        >
          <:legend>
            <.swatch color={:lift} label="extra visits (estimate)" />
            <.swatch :if={@revealed} color={:truth} label="real answer" />
          </:legend>
          <.bar_figure
            id="tv-attribution"
            title="Extra visits from each ad"
            desc="One bar for each ad with its estimated extra visits and likely range, and the real answer once shown."
            height={if @revealed, do: 300, else: 200}
            items={
              Enum.flat_map(@demo.spots, fn spot ->
                [
                  %{
                    label: spot.id,
                    value: spot.lift,
                    lower: spot.lift_lower,
                    upper: spot.lift_upper,
                    color: :lift
                  }
                ] ++
                  if @revealed do
                    [%{label: "#{spot.id}, real answer", value: spot.truth, color: :truth}]
                  else
                    []
                  end
              end)
            }
          />
        </.figure>

        <div class="grid gap-4 sm:grid-cols-[1fr_minmax(240px,0.8fr)]">
          <.verdict_card
            verdict={verdict_line(@demo.spots)}
            tone={if Enum.any?(@demo.spots, & &1.earned?), do: :lift, else: :neutral}
          >
            <p>
              We say an ad worked when its whole likely range is above zero. If the range includes
              zero, its extra visits could just be luck.
            </p>
            <:stat
              :for={spot <- @demo.spots}
              label={spot.id}
              value={"#{signed(spot.lift)} visits"}
              hint={"likely between #{signed(spot.lift_lower)} and #{signed(spot.lift_upper)}"}
            />
            <:stat
              label="All three ads"
              value={"#{signed(@demo.attributed_sum)} visits"}
            />
          </.verdict_card>

          <.reveal_truth
            revealed={@revealed}
            truth={truth_line(@demo.spots)}
            grade={grade_line(@demo.spots)}
          />
        </div>

        <.section_heading
          class="mt-12"
          eyebrow="A bit more detail"
          title="How do you share credit fairly?"
        >
          Say Ads B and C overlap and 60 extra people visit. Imagine the ads being added one at a
          time. If B comes first, how many visitors does it add? How many does C add after that?
          Now swap the order and ask again. Each ad's share is the average of what it adds over
          every possible order. Nobody's share depends on who happens to be listed first, and the
          shares always add up to the total.
        </.section_heading>

        <.expert_terms>
          <:term name="Spot">One showing of a TV ad.</:term>
          <:term name="Attribution">Deciding how much credit each ad gets.</:term>
          <:term name="Attribution window">
            The {Tv.window_hours()} hours after an ad airs, when visits can be credited to it.
          </:term>
          <:term name="Shapley value">
            The fair-share rule described above. It comes from game theory, where it is used to
            split winnings between players who worked together.
          </:term>
          <:term name="Counterfactual">What would have happened without any ads.</:term>
        </.expert_terms>

        <.under_the_hood code={Tv.code_snippet()} />

        <div class="mt-10 grid gap-4 md:grid-cols-3">
          <.cross_link
            navigate={~p"/demos/marketing"}
            eyebrow="Example: an online shop"
            title="Did the ads bring in more orders?"
          >
            A simpler question: one set of ads, so there is no credit to share.
          </.cross_link>
          <.cross_link
            navigate={~p"/engine/counterfactual"}
            eyebrow="How it works, step 6"
            title="Predicting what would have happened"
          >
            Where the "without any ads" line comes from.
          </.cross_link>
          <.cross_link
            navigate={~p"/speed"}
            eyebrow="Speed"
            title="The quick way and the thorough way"
          >
            This page uses the quick way, so it can start over each time you move an ad.
          </.cross_link>
        </div>
      </div>
    </Layouts.app>
    """
  end

  defp verdict_line(spots) do
    earned = Enum.filter(spots, & &1.earned?)
    missed = Enum.reject(spots, & &1.earned?)

    case {earned, missed} do
      {_, []} ->
        "All three ads probably brought in visitors."

      {[], _} ->
        "Can't tell for any of the three. This could easily be luck."

      _ ->
        "#{join_names(names(earned))} probably brought in visitors. Can't tell for #{join_names(names(missed))}."
    end
  end

  defp truth_line(spots) do
    extra =
      spots
      |> Enum.map(fn spot -> "#{spot.id} brought in #{fmt(spot.truth)}" end)
      |> join_names()

    "#{extra} extra visits. Each burst was biggest in the first hour and faded over the next 7."
  end

  defp grade_line(spots) do
    recovered = Enum.count(spots, fn s -> s.truth >= s.lift_lower and s.truth <= s.lift_upper end)

    case recovered do
      3 ->
        "BstsNx got all three right: each real answer is inside its likely range."

      n ->
        "BstsNx got #{n} of 3 right: that many real answers are inside their likely ranges. " <>
          "When ads overlap, the range for each one is only approximate, so expect a few more misses."
    end
  end

  defp overlap_note([]) do
    "Right now no ads overlap, so each one gets all the credit for its own hours. " <>
      "Move two ads within 8 hours of each other to see them share."
  end

  defp overlap_note(groups) do
    listed = groups |> Enum.map(&join_names/1) |> Enum.join("; ")

    "Right now #{listed} overlap. A visitor in the shared hours could have come from " <>
      "more than one ad, so those ads split the credit. The split below is a fair-share rule, " <>
      "explained at the bottom of this page."
  end

  defp names(spots), do: Enum.map(spots, & &1.id)

  defp join_names([a]), do: a
  defp join_names([a, b]), do: "#{a} and #{b}"

  defp join_names(list) do
    {rest, [last]} = Enum.split(list, -1)
    Enum.join(rest, ", ") <> " and " <> last
  end
end
