defmodule BstsSiteWeb.Story do
  @moduledoc """
  The site's storytelling components.

  The recurring devices:

    * `figure/1`: every chart is numbered and has a caption that says, in
      everyday words, what is drawn. The caption carries the timing badge.
    * `exec_badge/1`: how long the calculation took, and whether it was run
      just now or saved from an earlier run.
    * `reveal_truth/1`: the real answer, covered until the visitor asks for it.
    * `expert_terms/1`: the one place on a page where technical terms go, each
      paired with the everyday words the page used for it.
    * `under_the_hood/1`: the actual Elixir the page runs, highlighted
      server-side with Makeup.
    * `verdict_card/1`: the plain-language answer with its likely range.
    * `mantra/1`: learn the usual pattern → predict → compare.
  """

  use Phoenix.Component

  @doc """
  A numbered chart. The body slot holds the chart; `caption` says what is
  drawn; optional `execution` renders the timing badge.
  """
  attr(:no, :string, required: true, doc: ~s(figure number, e.g. "1" or "3.2"))
  attr(:caption, :string, required: true)
  attr(:execution, :map, default: nil, doc: "the library's execution metadata map")
  attr(:class, :string, default: nil)
  slot(:inner_block, required: true)
  slot(:legend)

  def figure(assigns) do
    ~H"""
    <figure class={["my-6", @class]}>
      <div class="rounded-md border border-(--color-grid) bg-(--color-paper-raised) p-3 sm:p-4">
        {render_slot(@inner_block)}
      </div>
      <figcaption class="figure-caption mt-2 flex flex-wrap items-baseline gap-x-3 gap-y-1 px-1">
        <span>
          <span class="fig-no">Chart {@no}</span>: {@caption}
        </span>
        <span :if={@legend != []} class="inline-flex flex-wrap items-center gap-x-3">
          {render_slot(@legend)}
        </span>
        <.exec_badge :if={@execution} execution={@execution} class="ml-auto" />
      </figcaption>
    </figure>
    """
  end

  @doc "A legend swatch for figure captions."
  attr(:color, :atom, required: true, values: [:ink, :model, :lift, :truth])
  attr(:label, :string, required: true)
  attr(:dash, :boolean, default: false)

  def swatch(assigns) do
    ~H"""
    <span class="inline-flex items-center gap-1.5 whitespace-nowrap">
      <svg viewBox="0 0 20 6" class="w-5 h-1.5" aria-hidden="true">
        <line
          x1="0"
          y1="3"
          x2="20"
          y2="3"
          stroke={BstsSiteWeb.Charts.color(@color)}
          stroke-width="2.5"
          stroke-dasharray={if @dash, do: "4 3"}
        />
      </svg>
      {@label}
    </span>
    """
  end

  @doc """
  How long the calculation behind a figure took, from the library's own
  execution metadata. The method name is in the tooltip.

  Some pages serve a saved default result (`BstsSite.Demos.DefaultCache`)
  to every visitor's first mount; on a cache hit the execution map carries
  `cached: true`, and the badge says so instead of claiming the figure was
  calculated just now for this visitor.
  """
  attr(:execution, :map, required: true)
  attr(:class, :string, default: nil)

  def exec_badge(assigns) do
    ~H"""
    <span class={["exec-badge", @class]} title={"Method: #{@execution.method_used}"}>
      <span class="exec-dot" aria-hidden="true"></span>
      <span>{timing_text(@execution)}</span>
    </span>
    """
  end

  defp timing_text(%{cached: true, elapsed_ms: ms}), do: "calculated earlier in #{ms} ms, saved"
  defp timing_text(%{elapsed_ms: ms}), do: "calculated just now in #{ms} ms"

  @doc """
  The plain-language answer. `tone` colors the leading verdict word:
  :lift for effects, :truth when the real answer was found, :neutral otherwise.
  """
  attr(:verdict, :string, required: true, doc: ~s(e.g. "Yes, the campaign worked."))
  attr(:tone, :atom, default: :lift, values: [:lift, :truth, :neutral, :warning])
  attr(:class, :string, default: nil)
  attr(:rest, :global, include: ~w(role aria-live aria-busy))
  slot(:inner_block)

  slot :stat, doc: "key numbers" do
    attr(:label, :string, required: true)
    attr(:value, :string, required: true)
    attr(:hint, :string)
  end

  def verdict_card(assigns) do
    ~H"""
    <div
      {@rest}
      class={[
        "verdict-card min-w-0 rounded-md p-4 sm:p-5",
        verdict_class(@tone),
        @class
      ]}
    >
      <p class="font-display text-lg sm:text-xl font-semibold break-words">{@verdict}</p>
      <div :if={@inner_block != []} class="report-prose mt-1 text-sm text-(--color-ink-soft)">
        {render_slot(@inner_block)}
      </div>
      <dl :if={@stat != []} class="mt-3 flex flex-wrap gap-x-8 gap-y-2">
        <div :for={stat <- @stat} class="min-w-0">
          <dt class="font-data text-[0.65rem] uppercase tracking-wider text-(--color-ink-faint)">
            {stat.label}
          </dt>
          <dd class="font-data text-base font-medium tabular-nums break-words">
            {stat.value}
            <span :if={stat[:hint]} class="text-xs font-normal text-(--color-ink-faint)">
              {stat.hint}
            </span>
          </dd>
        </div>
      </dl>
    </div>
    """
  end

  defp verdict_class(:lift), do: "verdict-card-lift"
  defp verdict_class(:truth), do: "verdict-card-truth"
  defp verdict_class(:warning), do: "verdict-card-warning"
  defp verdict_class(:neutral), do: "verdict-card-neutral"

  @doc """
  The real answer. We made up the data, so we know it. The estimate stands on
  its own before the reveal, and is checked against the real answer after.

  The parent LiveView owns the `revealed` flag and handles the event
  (default: "reveal_truth").
  """
  attr(:revealed, :boolean, required: true)
  attr(:event, :string, default: "reveal_truth")
  attr(:label, :string, default: "Show the real answer")
  attr(:truth, :string, required: true, doc: "the real answer, as a sentence")
  attr(:grade, :string, default: nil, doc: "how the estimate did against it")
  attr(:class, :string, default: nil)

  def reveal_truth(assigns) do
    ~H"""
    <div class={[
      "rounded-md border border-dashed p-4",
      @revealed && "border-(--color-truth)",
      !@revealed && "border-(--color-ink-faint)",
      @class
    ]}>
      <div class="flex flex-wrap items-center justify-between gap-2">
        <span class="font-data text-[0.65rem] uppercase tracking-wider text-(--color-ink-faint)">
          The real answer (we made up this data, so we know it)
        </span>
        <button
          :if={!@revealed}
          type="button"
          phx-click={@event}
          class="btn btn-sm btn-outline font-data text-xs"
        >
          {@label}
        </button>
      </div>
      <p class="mt-2 font-prose text-base">
        <span class={["redacted px-2 py-0.5", @revealed && "revealed"]} aria-live="polite">
          {if @revealed, do: @truth, else: placeholder_for(@truth)}
        </span>
      </p>
      <p :if={@revealed && @grade} class="report-prose mt-2 text-sm text-(--color-ink-soft)">
        {@grade}
      </p>
    </div>
    """
  end

  # Keep the redaction bar roughly the same width as the hidden text.
  defp placeholder_for(text), do: String.duplicate("█", min(String.length(text), 36))

  @doc """
  Collapsible panel showing the real, copy-pasteable Elixir the demo runs.
  Highlighted server-side with Makeup, no client JS.
  """
  attr(:code, :string, required: true)
  attr(:title, :string, default: "For programmers: the code behind this page")
  attr(:class, :string, default: nil)

  def under_the_hood(assigns) do
    assigns = assign(assigns, :highlighted, highlight(assigns.code))

    ~H"""
    <details class={["group my-4 rounded-md border border-(--color-grid)", @class]}>
      <summary class="flex min-h-11 cursor-pointer select-none items-center gap-2 px-4 py-2.5 font-data text-xs text-(--color-ink-soft) hover:text-(--color-ink)">
        <span class="transition-transform group-open:rotate-90" aria-hidden="true">▸</span>
        {@title}
      </summary>
      <div class="code-block !rounded-t-none border-t border-(--color-grid)">
        <pre><code>{Phoenix.HTML.raw(@highlighted)}</code></pre>
      </div>
    </details>
    """
  end

  defp highlight(code) do
    Makeup.highlight_inner_html(code, lexer: Makeup.Lexers.ElixirLexer)
  rescue
    _ -> Phoenix.HTML.html_escape(code) |> Phoenix.HTML.safe_to_string()
  end

  @doc """
  The three steps behind every page: learn the usual pattern, predict what
  would have happened, compare. `active` lights the step the page is about.
  """
  attr(:active, :atom, default: nil, values: [nil, :decompose, :project, :compare])
  attr(:class, :string, default: nil)

  def mantra(assigns) do
    ~H"""
    <div class={["flex flex-wrap items-center gap-2", @class]}>
      <span class={["mantra-step", @active == :decompose && "active"]}>1. Learn what's normal</span>
      <span class="text-(--color-ink-faint)" aria-hidden="true">→</span>
      <span class={["mantra-step", @active == :project && "active"]}>2. Predict</span>
      <span class="text-(--color-ink-faint)" aria-hidden="true">→</span>
      <span class={["mantra-step", @active == :compare && "active"]}>3. Compare</span>
    </div>
    """
  end

  @doc """
  What the experts call it: each technical term next to the everyday words the
  page used. This is the only place in a page's prose where jargon belongs, so
  a reader can ignore it and an expert can find their footing.
  """
  attr(:class, :string, default: nil)

  slot :term, required: true do
    attr(:name, :string, required: true)
  end

  def expert_terms(assigns) do
    ~H"""
    <section class={["my-8 rounded-md border border-(--color-grid) p-4 sm:p-5", @class]}>
      <h2 class="font-display text-lg font-bold">What the experts call it</h2>
      <p class="mt-1 text-sm text-(--color-ink-soft)">
        You don't need these words to use this page. They help if you want to read more.
      </p>
      <dl class="mt-3 grid gap-x-6 gap-y-3 text-sm sm:grid-cols-[minmax(0,14rem)_1fr]">
        <div :for={term <- @term} class="contents">
          <dt class="font-semibold">{term.name}</dt>
          <dd class="report-prose -mt-2 text-(--color-ink-soft) sm:mt-0">{render_slot(term)}</dd>
        </div>
      </dl>
    </section>
    """
  end

  @doc "Cross-link card to a related page."
  attr(:navigate, :string, required: true)
  attr(:eyebrow, :string, required: true)
  attr(:title, :string, required: true)
  attr(:class, :string, default: nil)
  slot(:inner_block)

  def cross_link(assigns) do
    ~H"""
    <.link
      navigate={@navigate}
      class={[
        "min-w-0 [overflow-wrap:anywhere]",
        "block rounded-md border border-(--color-grid) bg-(--color-paper-raised) p-4",
        "transition-colors hover:border-(--color-model)",
        @class
      ]}
    >
      <div class="font-data text-[0.65rem] uppercase tracking-wider text-(--color-ink-faint)">
        {@eyebrow}
      </div>
      <div class="font-display mt-1 font-semibold">{@title} <span aria-hidden="true">→</span></div>
      <div :if={@inner_block != []} class="mt-1 text-sm text-(--color-ink-soft)">
        {render_slot(@inner_block)}
      </div>
    </.link>
    """
  end

  @doc "Section eyebrow + display heading for report sections."
  attr(:eyebrow, :string, default: nil)
  attr(:title, :string, required: true)
  attr(:level, :integer, default: 2, values: [1, 2])
  attr(:class, :string, default: nil)
  slot(:inner_block)

  def section_heading(assigns) do
    ~H"""
    <header class={["mb-4", @class]}>
      <div :if={@eyebrow} class="font-data text-xs uppercase tracking-[0.15em] text-(--color-lift)">
        {@eyebrow}
      </div>
      <h1 :if={@level == 1} class="font-display mt-1 text-3xl font-bold sm:text-4xl">
        {@title}
      </h1>
      <h2 :if={@level == 2} class="font-display mt-1 text-2xl font-bold sm:text-3xl">
        {@title}
      </h2>
      <div :if={@inner_block != []} class="report-prose mt-2 text-(--color-ink-soft)">
        {render_slot(@inner_block)}
      </div>
    </header>
    """
  end

  @doc "A labeled range slider that pushes a phx-change event from its form."
  attr(:name, :string, required: true)
  attr(:label, :string, required: true)
  attr(:min, :any, required: true)
  attr(:max, :any, required: true)
  attr(:step, :any, default: 1)
  attr(:value, :any, required: true)
  attr(:display, :string, default: nil, doc: "formatted current value")
  attr(:class, :string, default: nil)

  def param_slider(assigns) do
    ~H"""
    <label class={["block", @class]}>
      <div class="flex items-baseline justify-between gap-2">
        <span class="font-data text-[0.7rem] uppercase tracking-wider text-(--color-ink-soft)">
          {@label}
        </span>
        <span class="font-data text-xs tabular-nums text-(--color-ink)">
          {@display || @value}
        </span>
      </div>
      <input
        type="range"
        name={@name}
        min={@min}
        max={@max}
        step={@step}
        value={@value}
        phx-debounce="150"
        class="range range-xs range-primary mt-1 w-full"
      />
    </label>
    """
  end
end
