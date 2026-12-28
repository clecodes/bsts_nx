defmodule BstsSiteWeb.Demos.AnomalyLive do
  @moduledoc """
  The website monitoring demo: add slowdowns to Monday and Tuesday and watch
  `BstsNx.Applications.AnomalyDetector` decide which hours were unusual,
  refit and rescored inline on every interaction.
  """
  use BstsSiteWeb, :live_view

  import BstsSite.Format

  alias BstsSite.Demos.Anomaly
  alias BstsSite.Demos.DefaultCache

  @impl true
  def mount(_params, _session, socket) do
    %{anomalies: anomalies, alpha: alpha, demo: demo} =
      DefaultCache.get(:anomaly, fn ->
        anomalies = Anomaly.default_anomalies()
        alpha = Anomaly.default_alpha()
        %{anomalies: anomalies, alpha: alpha, demo: Anomaly.run(anomalies, alpha)}
      end)

    {:ok,
     socket
     |> assign(page_title: "Is the website slowing down?")
     |> assign(anomalies: anomalies, alpha: alpha, hour: 15, magnitude: 20, revealed: false)
     |> assign(demo: demo)}
  end

  @impl true
  def handle_event("adjust", params, socket) do
    socket =
      assign(socket,
        hour: Anomaly.clamp_hour(params["hour"] || socket.assigns.hour),
        magnitude: Anomaly.clamp_magnitude(params["magnitude"] || socket.assigns.magnitude),
        alpha: Anomaly.clamp_alpha(params["alpha"] || socket.assigns.alpha)
      )

    {:noreply, rerun(socket)}
  end

  def handle_event("add_anomaly", _params, socket) do
    %{anomalies: anomalies, hour: hour, magnitude: magnitude} = socket.assigns
    {:noreply, rerun(assign(socket, anomalies: Anomaly.add_anomaly(anomalies, hour, magnitude)))}
  end

  def handle_event("remove_anomaly", %{"hour" => hour}, socket) do
    {:noreply,
     rerun(assign(socket, anomalies: Anomaly.remove_anomaly(socket.assigns.anomalies, hour)))}
  end

  def handle_event("clear_anomalies", _params, socket) do
    {:noreply, rerun(assign(socket, anomalies: []))}
  end

  def handle_event("reveal_truth", _params, socket) do
    {:noreply, assign(socket, revealed: true)}
  end

  defp rerun(socket) do
    assign(socket, demo: Anomaly.run(socket.assigns.anomalies, socket.assigns.alpha))
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} track={:questions}>
      <div class="mx-auto max-w-4xl">
        <.section_heading
          level={1}
          eyebrow="Example: a website"
          title="Is the website slowing down, or is this normal?"
        >
          Pages on this website usually load in about {fmt(hd(@demo.predicted))} milliseconds, or
          thousandths of a second. It is never exactly the same: some hours are a little faster and some a
          little slower. That is normal, and nobody should be woken up for it. BstsNx learns what
          normal looks like from Wednesday to Sunday. Then it checks each hour of Monday and
          Tuesday morning, and raises an alarm when an hour is too unusual.
        </.section_heading>

        <p class="report-prose mt-4 text-sm text-(--color-ink-soft)">
          We made up this website, and we have slowed it down twice: by {obvious_default().magnitude}&nbsp;ms
          on {time(obvious_default().hour)}, which is easy to see, and by {subtle_default().magnitude}&nbsp;ms on {time(
            subtle_default().hour
          )}, which is not. (ms is short for milliseconds.) Add your own slowdowns below.
        </p>

        <form
          id="anomaly-controls"
          phx-change="adjust"
          class="mt-5 grid gap-x-8 gap-y-3 sm:grid-cols-3"
        >
          <.param_slider
            name="hour"
            label="When"
            min={Anomaly.hour_range().first}
            max={Anomaly.hour_range().last}
            value={@hour}
            display={time(@hour)}
          />
          <.param_slider
            name="magnitude"
            label="How much slower"
            min={Anomaly.magnitude_range().first}
            max={Anomaly.magnitude_range().last}
            value={@magnitude}
            display={"+#{@magnitude} ms"}
          />
          <label class="block">
            <div class="flex items-baseline justify-between gap-2">
              <span class="font-data text-[0.7rem] uppercase tracking-wider text-(--color-ink-soft)">
                How easily to raise an alarm
              </span>
              <span class="font-data text-xs tabular-nums text-(--color-ink)">
                beyond ±{fmt1(@demo.tolerance_ms)} ms
              </span>
            </div>
            <select name="alpha" class="select select-sm mt-1 w-full font-data text-sm">
              <option value="0.01" selected={@alpha == 0.01}>
                Rarely
              </option>
              <option value="0.05" selected={@alpha == 0.05}>
                Normally
              </option>
              <option value="0.10" selected={@alpha == 0.10}>
                Easily
              </option>
            </select>
          </label>
        </form>

        <div class="mt-4 flex flex-wrap items-center gap-2">
          <button
            type="button"
            phx-click="add_anomaly"
            class="btn btn-sm btn-outline font-data text-xs"
          >
            Add a {@magnitude} ms slowdown on {time(@hour)}
          </button>
          <span
            :for={a <- @demo.anomalies}
            class="inline-flex items-center gap-1.5 rounded-full border border-(--color-grid) bg-(--color-paper-raised) px-3 py-1 font-data text-xs tabular-nums"
          >
            {time(a.hour)}: {a.magnitude} ms slower
            <button
              type="button"
              phx-click="remove_anomaly"
              phx-value-hour={a.hour}
              class="touch-target rounded-full text-(--color-ink-faint) hover:text-(--color-lift)"
              aria-label={"Remove the slowdown on #{time(a.hour)}"}
            >
              ×
            </button>
          </span>
          <button
            :if={@demo.anomalies != []}
            type="button"
            phx-click="clear_anomalies"
            class="btn btn-sm btn-ghost font-data text-xs text-(--color-ink-faint)"
          >
            Remove all
          </button>
        </div>

        <.figure
          no="1"
          caption="How long pages took to load, hour by hour. The dashed blue line is what BstsNx expects for the next hour, and the blue shading is the normal range around it. A pink cross marks each hour outside the normal range: an alarm."
          execution={@demo.execution}
        >
          <:legend>
            <.swatch color={:ink} label="load time" />
            <.swatch color={:model} label="expected load time" dash />
            <.swatch color={:lift} label="alarm" />
            <.swatch :if={@revealed} color={:truth} label="real slowdown" />
          </:legend>
          <.line_figure
            id="anomaly-stream"
            title="Page load time, hour by hour"
            desc="Load times from Wednesday to Tuesday noon. From Monday, a dashed line shows the expected load time with its normal range, and markers show the alarms."
            height={320}
            y_label="page load time in milliseconds"
            x_ticks={Enum.with_index(~w(Wed Thu Fri Sat Sun Mon Tue), &{24 * &2, &1})}
            series={[
              %{points: @demo.observations, color: :ink, width: 1.5},
              %{
                points: @demo.predicted,
                x_offset: @demo.window_start,
                color: :model,
                dash: true,
                width: 2.0
              }
            ]}
            bands={[
              %{
                lower: @demo.band_lower,
                upper: @demo.band_upper,
                x_offset: @demo.window_start,
                fill: "var(--color-model-band)"
              }
            ]}
            vlines={[%{x: @demo.window_start, label: "checking starts"}]}
            markers={stream_markers(@demo, @revealed)}
          />
        </.figure>

        <.figure
          no="2"
          caption="How unusual each hour was. 0 means pages loaded exactly as fast as expected. Any hour above the top dotted line or below the bottom one raises an alarm. Changing how easily it raises an alarm moves those lines."
          execution={@demo.execution}
        >
          <:legend>
            <.swatch color={:model} label="how unusual" />
            <.swatch color={:ink} label="alarm lines" dash />
            <.swatch color={:lift} label="alarm" />
            <.swatch :if={@revealed} color={:truth} label="real slowdown" />
          </:legend>
          <.line_figure
            id="anomaly-zscores"
            title="How unusual each hour was"
            desc="A score for each hour of Monday and Tuesday morning, with alarm lines above and below zero. Markers show the alarms and, once shown, the real slowdowns."
            height={240}
            y_label="how unusual (0 = exactly as expected)"
            x_ticks={
              for h <- [0, 6, 12, 18, 24, 30],
                  do: {h, String.replace(time(h), ~r/^(...)\w* at/, "\\1")}
            }
            series={[%{points: @demo.z_scores, color: :model, width: 1.75}]}
            hlines={[%{y: @demo.threshold}, %{y: -@demo.threshold}]}
            markers={z_markers(@demo, @revealed)}
          />
        </.figure>

        <p class="report-prose text-sm text-(--color-ink-soft)">
          There is no perfect setting. If alarms are rare, small slowdowns slip through. If alarms
          come easily, normal hours set them off. With the current setting, expect about {fmt1(
            @demo.expected_false_alarms
          )} false alarms in {Anomaly.window_hours()} perfectly normal hours. BstsNx also keeps
          learning as it goes. After a big slowdown it expects slower pages for the next few hours,
          and you can see the dashed line rise.
        </p>

        <div class="mt-4 grid gap-4 sm:grid-cols-[1fr_minmax(240px,0.8fr)]">
          <.verdict_card verdict={verdict_line(@demo)} tone={verdict_tone(@demo)}>
            <:stat
              label="Alarms"
              value={"#{length(@demo.flagged_hours)} in #{Anomaly.window_hours()} hours"}
            />
            <:stat
              label="Normal range"
              value={"±#{fmt1(@demo.tolerance_ms)} ms"}
              hint="around the expected load time"
            />
          </.verdict_card>

          <.reveal_truth
            revealed={@revealed}
            truth={truth_line(@demo)}
            grade={grade_line(@demo)}
          />
        </div>

        <.expert_terms>
          <:term name="Latency">How long something takes to respond. Here, page load time.</:term>
          <:term name="Anomaly">An hour outside the normal range.</:term>
          <:term name="z-score">
            The "how unusual" number: how far off the expected value was, divided by how far off it
            usually is. The current alarm lines are at ±{fmt2(@demo.threshold)}.
          </:term>
          <:term name="Alpha, or significance level">
            How easily to raise an alarm, written as the share of normal hours that set one off.
            It is {fmt_alpha(@alpha)} right now.
          </:term>
          <:term name="Kalman filter">
            The method that updates the expected load time after every hour.
          </:term>
        </.expert_terms>

        <.under_the_hood code={Anomaly.code_snippet()} />

        <div class="mt-8 grid gap-4 sm:grid-cols-2">
          <.cross_link
            navigate={~p"/engine/kalman"}
            eyebrow="How it works, step 2"
            title="Finding the real value behind shaky measurements"
          >
            How BstsNx keeps its idea of "normal" up to date, one measurement at a time.
          </.cross_link>
          <.cross_link
            navigate={~p"/speed"}
            eyebrow="Speed"
            title="The quick way and the thorough way"
          >
            Checking a website has to be fast. This page uses the quick way.
          </.cross_link>
        </div>
      </div>
    </Layouts.app>
    """
  end

  # -- Figure markers --------------------------------------------------------

  defp stream_markers(demo, revealed) do
    truth =
      if revealed do
        Enum.map(demo.anomalies, fn a ->
          %{x: demo.window_start + a.hour, y: obs_at(demo, a.hour), color: :truth, shape: :dot}
        end)
      else
        []
      end

    flags =
      Enum.map(demo.flagged_hours, fn h ->
        %{x: demo.window_start + h, y: obs_at(demo, h), color: :lift, shape: :x}
      end)

    truth ++ flags
  end

  defp z_markers(demo, revealed) do
    truth =
      if revealed do
        Enum.map(demo.anomalies, fn a ->
          %{x: a.hour, y: Enum.at(demo.z_scores, a.hour), color: :truth, shape: :dot}
        end)
      else
        []
      end

    flags =
      Enum.map(demo.flagged_hours, fn h ->
        %{x: h, y: Enum.at(demo.z_scores, h), color: :lift, shape: :x}
      end)

    truth ++ flags
  end

  defp obs_at(demo, hour), do: Enum.at(demo.observations, demo.window_start + hour)

  # -- Verdict ---------------------------------------------------------------

  defp verdict_line(%{anomalies: [], flagged_hours: []}) do
    "All quiet. No alarms."
  end

  defp verdict_line(%{anomalies: [], flagged_hours: flagged}) do
    "#{length(flagged)} #{plural(length(flagged), "false alarm", "false alarms")}. Nothing was wrong, but #{plural(length(flagged), "an hour", "some hours")} looked unusual by chance."
  end

  defp verdict_line(%{anomalies: planted, hits: hits, misses: [], false_alarms: []}) do
    "Caught #{length(hits)} of #{length(planted)} slowdowns, with no false alarms."
  end

  defp verdict_line(%{anomalies: planted, hits: hits, misses: misses}) when misses != [] do
    "Caught #{length(hits)} of #{length(planted)} slowdowns. #{length(misses)} looked too much like a normal hour."
  end

  defp verdict_line(%{anomalies: planted, hits: hits, false_alarms: fa}) do
    "Caught #{length(hits)} of #{length(planted)} slowdowns, but also raised #{length(fa)} #{plural(length(fa), "false alarm", "false alarms")}."
  end

  defp verdict_tone(%{anomalies: [], flagged_hours: []}), do: :neutral

  defp verdict_tone(%{misses: [], false_alarms: [], anomalies: planted}) when planted != [],
    do: :truth

  defp verdict_tone(_demo), do: :warning

  # -- Reveal ----------------------------------------------------------------

  defp truth_line(%{anomalies: []}) do
    "There were no slowdowns, so every alarm is a false one."
  end

  defp truth_line(%{anomalies: anomalies}) do
    "The website really slowed down on " <>
      Enum.map_join(anomalies, ", ", fn a -> "#{time(a.hour)} (by #{a.magnitude} ms)" end) <> "."
  end

  defp grade_line(%{anomalies: [], flagged_hours: []}) do
    "BstsNx agreed: no alarms."
  end

  defp grade_line(demo) do
    [misses_sentence(demo), false_alarm_sentence(demo), clean_sentence(demo)]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(" ")
  end

  defp misses_sentence(%{misses: []}), do: nil

  defp misses_sentence(demo) do
    detail =
      Enum.map_join(demo.misses, "; ", fn h ->
        a = Enum.find(demo.anomalies, &(&1.hour == h))
        "#{time(h)}, #{a.magnitude} ms slower"
      end)

    "Missed: #{detail}. A slowdown that small looks just like a normal hour. Raising alarms more easily might catch it."
  end

  defp false_alarm_sentence(%{false_alarms: []}), do: nil

  defp false_alarm_sentence(%{anomalies: []} = demo) do
    "False #{plural(length(demo.false_alarms), "alarm", "alarms")}: #{alarm_times(demo)}. #{plural(length(demo.false_alarms), "That was a normal hour", "Those were normal hours")} that looked unusual by chance."
  end

  defp false_alarm_sentence(demo) do
    "It also raised an alarm for #{alarm_times(demo)}, when we added nothing. That is either chance, or BstsNx still adjusting after a real slowdown."
  end

  defp clean_sentence(%{misses: [], false_alarms: [], hits: hits}) when hits != [] do
    "Every real slowdown set off an alarm, and nothing else did."
  end

  defp clean_sentence(_demo), do: nil

  defp alarm_times(demo), do: Enum.map_join(demo.false_alarms, ", ", &time/1)

  # -- Defaults for copy -------------------------------------------------------

  defp obvious_default, do: Enum.max_by(Anomaly.default_anomalies(), & &1.magnitude)
  defp subtle_default, do: Enum.min_by(Anomaly.default_anomalies(), & &1.magnitude)

  # -- Formatting ------------------------------------------------------------

  defp time(hour), do: day_and_time(hour, Anomaly.days())

  defp fmt_alpha(alpha), do: :erlang.float_to_binary(alpha * 1.0, decimals: 2)

  defp plural(1, singular, _plural), do: singular
  defp plural(_n, _singular, plural), do: plural
end
