defmodule BstsSiteWeb.CheckLive do
  @moduledoc """
  /check: "Could your data show whether a change worked?"

  Visitors upload daily numbers from several places and learn how big an effect
  would have to be to notice it, before they pay for the change. It never
  estimates an effect. Opens on the example stores of `/demos/places`.

  The file stays in this process: `BstsSiteWeb.MemoryUpload` keeps it off the
  disk, and `BstsSite.PlaceFile` keeps it out of the logs.
  """
  use BstsSiteWeb, :live_view

  import BstsSite.Format

  alias BstsSite.Demos.PlanCheck
  alias BstsSite.PlaceFile
  alias BstsSiteWeb.{AsyncDemo, MemoryUpload}

  @max_bytes 5_000_000
  @sizes 1..100

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(page_title: "Could your data show whether a change worked?")
     |> assign(issues_url: Application.get_env(:bsts_site, :github_url) <> "/issues/new")
     |> assign(running: false, busy: false, error: false, upload_error: nil)
     |> assign(direction: :rise, size: 5, result: nil)
     |> use_example()
     |> allow_upload(:file,
       accept: ~w(.csv),
       max_entries: 1,
       max_file_size: @max_bytes,
       auto_upload: true,
       progress: &handle_progress/3,
       writer: fn _name, _entry, _socket -> {MemoryUpload, []} end
     )
     |> AsyncDemo.open_with_default(:plan_check,
       key: :plan,
       work: &default_fit/0,
       apply_cached: fn socket, result -> assign(socket, result: result) end
     )}
  end

  @doc "The example every visitor opens on (also primed at boot)."
  def default_fit, do: PlanCheck.default_fit()

  defp use_example(socket) do
    example = PlanCheck.example()
    show(socket, %{example | id: :example}, PlanCheck.example_changed(example))
  end

  defp show(socket, file, changed) do
    assign(socket,
      file: file,
      changed: changed,
      closed: PlaceFile.closed_weekdays(file),
      result: nil,
      busy: false,
      error: false,
      upload_error: nil
    )
  end

  defp handle_progress(:file, %{done?: true} = entry, socket) do
    content = consume_uploaded_entry(socket, entry, fn %{content: content} -> {:ok, content} end)

    case PlaceFile.parse(content) do
      {:ok, file} -> {:noreply, show(socket, file, [])}
      {:error, message} -> {:noreply, assign(socket, upload_error: message)}
    end
  end

  defp handle_progress(:file, _entry, socket), do: {:noreply, socket}

  @impl true
  # Sent when a file is chosen. A file LiveView refuses, such as one that is too
  # large, is dropped here so that the next choice starts clean.
  def handle_event("choose_file", _params, socket) do
    upload = socket.assigns.uploads.file

    refused =
      for entry <- upload.entries, reason <- upload_errors(upload, entry), do: {entry, reason}

    socket = assign(socket, upload_error: nil)

    {:noreply,
     Enum.reduce(refused, socket, fn {entry, reason}, socket ->
       socket |> cancel_upload(:file, entry.ref) |> assign(upload_error: refusal(reason))
     end)}
  end

  def handle_event("use_example", _params, socket), do: {:noreply, use_example(socket)}

  def handle_event("pick", params, socket) do
    ticked = List.wrap(params["changed"])
    # Boxes send positions, not names: a crash report prints the last event.
    # Never more places than can be compared.
    changed =
      socket.assigns.file.names
      |> Enum.with_index()
      |> Enum.filter(fn {_, position} -> to_string(position) in ticked end)
      |> Enum.map(&elem(&1, 0))
      |> Enum.take(PlanCheck.most_changed(socket.assigns.file))

    {:noreply, assign(socket, changed: changed, result: nil, busy: false, error: false)}
  end

  def handle_event("run", _params, %{assigns: %{changed: []}} = socket), do: {:noreply, socket}

  def handle_event("run", _params, socket) do
    %{file: file, changed: changed} = socket.assigns
    {:noreply, AsyncDemo.run_guarded(socket, :plan, fn -> PlanCheck.run(file, changed) end)}
  end

  def handle_event("expect", params, socket) do
    size =
      case Integer.parse(to_string(params["size"])) do
        {size, _} -> size |> max(@sizes.first) |> min(@sizes.last)
        :error -> socket.assigns.size
      end

    direction = if params["direction"] == "fall", do: :fall, else: :rise
    {:noreply, assign(socket, size: size, direction: direction)}
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  @impl true
  def handle_async(:plan, outcome, socket) do
    {:noreply,
     AsyncDemo.handle_result(socket, outcome,
       page: __MODULE__,
       stale?: fn result, socket ->
         {result.id, result.changed} != {socket.assigns.file.id, socket.assigns.changed}
       end,
       apply_result: fn socket, result -> assign(socket, result: result) end
     )}
  end

  defp refusal(:too_large), do: "This file is larger than 5 MB. Remove places or older days."
  defp refusal(:not_accepted), do: "This isn't a CSV file. In a spreadsheet, use \"Save as CSV\"."
  defp refusal(_), do: "We couldn't read this file. Choose one CSV file and try again."

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} track={:questions}>
      <section class="mx-auto max-w-4xl">
        <.section_heading
          level={1}
          eyebrow="Check your own data"
          title="Could your data show whether a change worked?"
        >
          Find out before you spend money on the change. Add daily numbers from several similar
          places, such as shops. You will see how big an effect would have to be for you to notice
          it. The page opens with 12 made-up stores, so you can see how it works first.
        </.section_heading>

        <div class="grid gap-6 md:grid-cols-2">
          <form id="check-upload" phx-change="choose_file" phx-submit="choose_file">
            <div
              phx-drop-target={@uploads.file.ref}
              class="rounded-md border border-dashed border-(--color-ink-soft) bg-(--color-paper-raised) p-5"
            >
              <label for={@uploads.file.ref} class="font-display block text-lg font-semibold">
                Choose a CSV file, or drop it here
              </label>
              <.live_file_input
                upload={@uploads.file}
                class="mt-3 block w-full text-sm file:mr-3 file:cursor-pointer file:rounded file:border file:border-solid file:border-(--color-ink-soft) file:bg-transparent file:px-4 file:py-2 file:font-medium"
                aria-describedby="check-privacy"
              />
              <p id="check-privacy" class="mt-3 text-sm text-(--color-ink-soft)">
                Up to 5 MB and {PlaceFile.max_places()} places. We don't save your file. It is read
                in memory and gone when you close the page.
              </p>
            </div>
          </form>
          <div>
            <p class="text-sm text-(--color-ink-soft)">
              One row for each place and day, with these names on the first line:
            </p>
            <pre
              class="font-data mt-2 overflow-x-auto rounded-md border border-(--color-grid) bg-(--color-paper-raised) p-3 text-xs leading-6"
              phx-no-format
            >date,place,value
    2025-01-06,Store 1,412
    2025-01-06,Store 2,388</pre>
            <p class="mt-2 text-sm text-(--color-ink-soft)">
              You need at least {PlanCheck.fewest_places()} places and 455 days. Leave a day out if a place was closed.
            </p>
          </div>
        </div>

        <.verdict_card
          :if={@upload_error}
          id="check-upload-error"
          class="mt-4"
          role="alert"
          tone={:warning}
          verdict="We couldn't use that file."
        >
          <p>{@upload_error}</p>
        </.verdict_card>
      </section>

      <section class="mx-auto mt-12 max-w-4xl">
        <.section_heading
          eyebrow={if @file.id == :example, do: "The example", else: "Your file"}
          title="Which places would get the change?"
        >
          Tick them below. The rest show what would probably have happened anyway.
        </.section_heading>

        <ul id="check-summary" class="report-prose list-disc space-y-1 pl-5 text-(--color-ink-soft)">
          <li>
            {length(@file.names)} places, from {date(@file.first)} to {date(@file.last)}<span :if={
              @file.trimmed?
            }>. We use the last two years of your file</span>
          </li>
          <li :for={line <- closed_lines(@closed, @file.names)}>{line}</li>
          <li :if={@file.not_positive > 0}>
            {@file.not_positive} numbers are zero or less. We treat those days as closed.
          </li>
        </ul>

        <p :if={PlanCheck.most_changed(@file) == 0} id="check-too-few" class="report-prose mt-4">
          <strong>This needs at least {PlanCheck.fewest_places()} places.</strong>
          Your file has {length(@file.names)}. Add places that won't get the change.
        </p>

        <form
          :if={PlanCheck.most_changed(@file) > 0}
          id="check-places"
          phx-change="pick"
          phx-submit="run"
          class="mt-4"
        >
          <fieldset>
            <legend class="text-sm text-(--color-ink-soft)">
              Tick up to {PlanCheck.most_changed(@file)}.
            </legend>
            <div class="mt-2 grid grid-cols-2 gap-x-4 gap-y-1 sm:grid-cols-3 md:grid-cols-4">
              <label
                :for={{name, position} <- Enum.with_index(@file.names)}
                class="touch-target flex items-center gap-2 text-sm"
              >
                <input
                  type="checkbox"
                  class="checkbox"
                  name="changed[]"
                  value={position}
                  checked={name in @changed}
                  disabled={
                    name not in @changed and length(@changed) >= PlanCheck.most_changed(@file)
                  }
                />
                <span class="min-w-0 [overflow-wrap:anywhere]">{name}</span>
              </label>
            </div>
          </fieldset>
          <div class="mt-5 flex flex-wrap items-center gap-3">
            <button
              :if={!@running}
              type="submit"
              id="check-run"
              disabled={@changed == []}
              class="btn btn-primary font-data text-sm"
            >
              Check this plan
            </button>
            <span
              :if={@running}
              role="status"
              aria-live="polite"
              aria-busy="true"
              class="font-data motion-safe:animate-pulse text-sm text-(--color-ink-soft)"
            >
              Trying it on every earlier week. With many places this can take a minute…
            </span>
            <button
              :if={@file.id != :example}
              type="button"
              id="check-example"
              phx-click="use_example"
              class="btn btn-ghost font-data text-sm"
            >
              Go back to the example
            </button>
          </div>
        </form>

        <.verdict_card
          :if={@busy}
          class="mt-4"
          role="status"
          aria-live="polite"
          tone={:warning}
          verdict="The server is busy with other visitors. Try again in a moment."
        />
        <.verdict_card
          :if={@error}
          class="mt-4"
          role="alert"
          tone={:warning}
          verdict="Something went wrong on our side. Reload the page to try again."
        />
      </section>

      <section :if={@result} id="check-result" class="mx-auto mt-12 max-w-4xl">
        <.verdict_card
          :if={@result.problem}
          id="check-problem"
          role="status"
          tone={:warning}
          verdict={elem(@result.problem, 0)}
        >
          <p>{elem(@result.problem, 1)}</p>
        </.verdict_card>

        <div :if={@result.rows != []}>
          <.section_heading eyebrow="The answer" title={headline(@result.rows, @direction)}>
            "Usually" means about 8 times out of 10. You could easily miss a smaller {@direction}.
          </.section_heading>

          <form
            id="check-expect"
            phx-change="expect"
            phx-submit="expect"
            class="flex flex-wrap items-center gap-2 text-sm"
          >
            <label for="check-direction">I expect the numbers to</label>
            <select id="check-direction" name="direction" class="select select-sm">
              <option value="rise" selected={@direction == :rise}>rise</option>
              <option value="fall" selected={@direction == :fall}>fall</option>
            </select>
            <label for="check-size">by about</label>
            <input
              type="number"
              id="check-size"
              name="size"
              min="1"
              max="100"
              value={@size}
              phx-debounce="300"
              class="select select-sm w-20"
              style="padding-right:0.5rem"
            /> %
          </form>

          <.figure
            no="1"
            caption={"The smallest #{@direction} you would usually notice, if you waited 2, 4 or 8 weeks. Shorter bars are better."}
            execution={@result.execution}
          >
            <:legend>
              <.swatch color={:model} label={"smallest #{@direction} you would usually notice"} />
            </:legend>
            <.bar_figure
              id="check-plan"
              title={"Smallest #{@direction} you would usually notice, by number of weeks"}
              desc="One bar for each length of study. A shorter bar means a smaller effect can be noticed."
              items={items(@result.rows, @direction)}
              unit="%"
              height={150}
            />
          </.figure>

          <.advice rows={@result.rows} direction={@direction} size={@size} />

          <p
            :if={(left_out = PlanCheck.unusable(@file, @result.changed)) != []}
            id="check-left-out"
            class="report-prose mt-4 text-sm text-(--color-ink-soft)"
          >
            We left out {PlanCheck.list(left_out)} from the comparison. They have too many gaps, or
            are closed on days when the places you ticked are open.
          </p>
        </div>
      </section>

      <section class="mx-auto mt-12 max-w-4xl">
        <.section_heading eyebrow="A bit more detail" title="Where does the answer come from?">
          BstsNx pretends the change happened in each earlier week, when nothing did, and sees how
          far off it would have been. If it is often wrong by 5%, you couldn't trust it to show a
          rise of 3%.
        </.section_heading>
        <div class="report-prose space-y-3 text-(--color-ink-soft)">
          <p>
            <strong>Regular closing days are fine.</strong>
            If a place is closed every Sunday, we leave Sundays out. A place has to be open at least
            five days a week.
          </p>
          <p>
            <strong>We have not tested it on shop sales.</strong>
            We tested it on people passing street counters, subway and bus rides, and parking
            payments. The likely ranges were right about as often as they claim to be. Other
            numbers may behave differently.
          </p>
          <p>
            <strong>Choose places for practical reasons.</strong>
            Don't try many combinations and keep the one with the smallest number. It probably just
            had a calm year, and the next one won't be as calm.
          </p>
          <p>
            <strong>This is only as good as the comparison.</strong>
            The change must not affect the other places, and nothing else should happen to the
            changed places at the same time. No calculation can check that.
          </p>
          <p>
            Planning a real study? <a href={@issues_url}>Tell us about it on GitHub</a>. That page
            is public, so don't post your numbers there.
          </p>
        </div>

        <.expert_terms>
          <:term name="Minimum detectable effect (at 80% power)">
            The smallest effect you would usually notice.
          </:term>
          <:term name="Synthetic control">
            Mixing the unchanged places into a stand-in for the changed ones.
          </:term>
          <:term name="Placebo test">
            Pretending a change happened when nothing did.
          </:term>
        </.expert_terms>

        <.under_the_hood code={PlanCheck.code_snippet()} />

        <div class="mt-8 grid gap-4 md:grid-cols-2">
          <.cross_link
            navigate={~p"/demos/places"}
            eyebrow="An example, start to finish"
            title="Did the new store layout sell more?"
          >
            The same 12 stores, before and after the change.
          </.cross_link>
          <.cross_link
            navigate={~p"/trust/honesty"}
            eyebrow="Can I trust it?"
            title="What it can't do"
          >
            When not to believe an answer from BstsNx.
          </.cross_link>
        </div>
      </section>
    </Layouts.app>
    """
  end

  attr(:rows, :list, required: true)
  attr(:direction, :atom, required: true)
  attr(:size, :integer, required: true)

  defp advice(assigns) do
    assigns =
      assign(assigns, advice: PlanCheck.advice(assigns.rows, assigns.direction, assigns.size))

    ~H"""
    <.verdict_card
      :if={match?({:yes, _}, @advice)}
      id="check-advice"
      tone={:neutral}
      verdict={"This study could work. Run it for #{elem(@advice, 1)} weeks."}
    >
      <p>
        You would usually notice a {@size}% {@direction}. Fix the places, the start date and the
        number of weeks before you look at any results.
      </p>
    </.verdict_card>
    <.verdict_card
      :if={match?({:no, _}, @advice)}
      id="check-advice"
      tone={:warning}
      verdict="Don't run this study as planned."
    >
      <p>
        You could easily miss a {@size}% {@direction}. The smallest this data would usually show is {pct_plain(
          elem(@advice, 1)
        )}. Changing more places often helps, and so does adding similar
        places to compare with.
      </p>
    </.verdict_card>
    """
  end

  defp headline(rows, direction) do
    row = Enum.min_by(rows, &PlanCheck.detectable(&1, direction))

    "After #{row.weeks} weeks, you would usually notice a #{direction} of #{pct_plain(PlanCheck.detectable(row, direction))} or more."
  end

  defp items(rows, direction) do
    for row <- rows do
      %{
        label: "#{row.weeks} weeks",
        value: Float.round(100.0 * PlanCheck.detectable(row, direction), 1),
        color: :model
      }
    end
  end

  defp date(day), do: Calendar.strftime(day, "%B %-d, %Y")

  # "Closed on Sundays: Store 1 and Store 2", one line for each set of days.
  defp closed_lines(closed, names) do
    names
    |> Enum.group_by(&closed[&1])
    |> Map.delete([])
    |> Enum.sort()
    |> Enum.map(fn {days, places} ->
      who =
        if length(places) == length(names), do: "every place", else: PlanCheck.list(places)

      "Closed on #{Enum.join(days, " and ")}: #{who}. We leave those days out."
    end)
  end
end
