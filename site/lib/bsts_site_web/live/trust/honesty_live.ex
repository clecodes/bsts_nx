defmodule BstsSiteWeb.Trust.HonestyLive do
  @moduledoc """
  What it can't do. The page with no demo: what the method can't tell anyone,
  then, for programmers, the library's maturity, lineage, license, conventions
  and gaps.
  """
  use BstsSiteWeb, :live_view

  @impl true
  def mount(_params, _session, socket) do
    {:ok, assign(socket, page_title: "What it can't do")}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} track={:trust}>
      <div class="mx-auto max-w-3xl">
        <.section_heading level={1} eyebrow="Can I trust it?" title="What it can't do">
          The other pages show BstsNx working. This one lists its limits. The first part is for
          everyone. The rest is for programmers deciding whether to use it.
        </.section_heading>

        <h3 class="font-display mt-8 text-xl font-bold">What it can't tell you</h3>
        <div class="report-prose mt-2 text-(--color-ink-soft)">
          <ul class="list-disc space-y-2 pl-5">
            <li>
              <strong>Why the numbers moved.</strong>
              It measures how far they moved away from normal. If two things changed on the same day,
              it can't tell you which one did it.
            </li>
            <li>
              <strong>Anything, without enough history.</strong>
              It has to see what normal looks like first. A few days of data are not enough.
            </li>
            <li>
              <strong>Small effects in jumpy data.</strong>
              If sales swing by 50 a day for no reason, an effect of 2 a day stays hidden. It will
              say "can't tell". That does not mean there was no effect.
            </li>
            <li>
              <strong>Anything for certain.</strong>
              Its likely ranges are built to be right about 19 times out of 20. So about 1 in 20
              will be wrong, and nothing on the screen will tell you which one.
            </li>
          </ul>
        </div>

        <h3 class="font-display mt-8 text-xl font-bold">About the charts on this site</h3>
        <div class="report-prose mt-2 text-(--color-ink-soft)">
          <p>
            We made up the data in every example. That is on purpose: it means we know the real
            answer and can check BstsNx against it. The calculations are real. BstsNx does them on
            our server, and nothing is a screenshot.
          </p>
          <p>
            The small label under a chart says how long its calculation took. "Calculated just now"
            means it ran for you. "Calculated earlier, saved" means it is the chart every visitor
            sees first, so we worked it out once and kept it. The time comes from the
            <code>execution</code>
            data that BstsNx returns with its results. A few functions, such as <code>PlaceStudy</code>, don't return a time, so the site measures it.
          </p>
        </div>

        <.section_heading class="mt-14" eyebrow="For programmers" title="The technical details">
          From here on this page uses technical terms. Each one is explained in the list called
          "What the experts call it" on the page where the idea comes up.
        </.section_heading>

        <h3 class="font-display mt-8 text-xl font-bold">Where it comes from</h3>
        <div class="report-prose mt-2 text-(--color-ink-soft)">
          <p>
            BstsNx is an early version ({BstsSite.library_version()}). It implements Bayesian
            structural time series and causal impact analysis, the approach of Brodersen et al., in
            pure Elixir on Nx. Two established R packages, <code>bsts</code>
            and <code>CausalImpact</code>, serve as the reference. The test suite has an optional part that runs the same analyses in
            R, through <code>BstsNx.RSidecar</code>, and compares the results. It needs a local R
            installation and is not used on this site. We don't claim that BstsNx matches or beats
            the R packages.
          </p>
          <p>
            The license is LGPL-2.1-only. The library is published on Hex, so you install it
            as an ordinary dependency. The
            <.link
              navigate={~p"/start"}
              class="underline underline-offset-4 text-(--color-model) hover:text-(--color-ink)"
            >start page</.link> has the exact lines.
          </p>
        </div>

        <h3 class="font-display mt-8 text-xl font-bold">How it counts days</h3>
        <div class="report-prose mt-2 text-(--color-ink-soft)">
          <p>
            Off-by-one mistakes are easy to make and hard to see, so the library's documentation
            spells out how it counts:
          </p>
          <blockquote class="rounded-sm border border-(--color-grid) bg-(--color-paper-raised) px-4 py-3">
            <p>Be explicit with index semantics:</p>
            <ul>
              <li>
                <code>pre_period</code>
                and <code>post_period</code>
                are <strong>1-based inclusive</strong>
              </li>
              <li>
                spot windows are <strong>0-based half-open</strong>
                (<code>[window_start, window_end)</code>)
              </li>
            </ul>
          </blockquote>
          <p>
            Spot windows count from the start of the <em>post-period</em>, not from the start of the
            whole series. When this site says "days 91 to 120", it counts the first day as day 1
            and includes both ends.
          </p>
        </div>

        <h3 class="font-display mt-8 text-xl font-bold">What is slow or missing</h3>
        <div class="report-prose mt-2 text-(--color-ink-soft)">
          <ul>
            <li>
              The compiled <code>defn</code> filter and smoother paths are
              scalar-oriented. Multi-dimensional state runs through the eager
              implementations.
            </li>
            <li>
              The structured Gibbs samplers currently learn a diagonal <code>Q</code> and
              a scalar observation variance <code>R</code>, and structured MCMC targets
              scalar observations per time step. Full multivariate-observation support
              is planned, not available.
            </li>
            <li>
              Structured MCMC on CPU is slow: minutes per run for models with a repeating pattern.
              So this site never runs it. Pages that use MCMC use the scalar version, and pages that
              need a repeating pattern use the filter.
            </li>
            <li>
              EMLX GPU execution for structured workflows is limited by missing linear
              algebra primitives. EMLX CPU, EXLA, and the pure BinaryBackend are the
              practical paths today.
            </li>
          </ul>
        </div>

        <h3 class="font-display mt-8 text-xl font-bold">Two quick methods that are not the same</h3>
        <div class="report-prose mt-2 text-(--color-ink-soft)">
          <p>
            The library has two ways to get an answer in milliseconds. <code>BstsNx.Operational</code>
            learns from the pre-period and predicts the post-period <em>without ever seeing what
            happened in it</em>. That is a true counterfactual.
            <code>BstsNx.CausalImpact.estimate_from_filter/3</code> is different, as its
            documentation says:
          </p>
          <blockquote class="rounded-sm border border-(--color-grid) bg-(--color-paper-raised) px-4 py-3">
            "RTS smoothing uses all non-masked observations, including those after the
            intervention period. The baseline is therefore an interpolation rather than a
            pure counterfactual forecast. This is acceptable when post-intervention
            observations outside the masked window are unaffected by treatment, but can
            introduce bias otherwise."
          </blockquote>
          <p>
            In other words, it can fill in a gap using data from both sides of it. This site uses it
            in two places: the quiz in step 1 of "How it works", and the "quick, fill the gap" bar
            on the Speed page. In both, the gap runs to the end of the data, so there is nothing
            after it to use. Everywhere else, "prediction without the change" comes from a method
            that never sees what happened after the change.
          </p>
        </div>

        <.under_the_hood
          code={two_lanes_code()}
          title="For programmers: the two quick methods side by side"
        />

        <div class="mt-10 grid gap-4 md:grid-cols-3">
          <.cross_link
            navigate={~p"/speed"}
            eyebrow="Speed"
            title="The quick way and the thorough way"
          >
            How long each one takes, measured while you watch.
          </.cross_link>
          <.cross_link
            navigate={~p"/trust/calibration"}
            eyebrow="How often is it right?"
            title="Five tests where we know the answer"
          >
            Five made-up cafés, five hidden answers.
          </.cross_link>
          <.cross_link navigate={~p"/start"} eyebrow="For programmers" title="Install it">
            Add it to your project and run a first example.
          </.cross_link>
        </div>
      </div>
    </Layouts.app>
    """
  end

  defp two_lanes_code do
    ~S"""
    # Forecast-first: fits the pre-period, projects days 97-144 without
    # ever seeing them. An honest counterfactual, in milliseconds.
    prepared = BstsNx.Operational.prepare(spec, {1, 96}, {97, 144})
    result = BstsNx.Operational.run(prepared, observations, [], return: :lists)
    result.execution.method_used
    #=> :scalar_forecast_filter

    # Mask-and-smooth: masks the window, then RTS-smooths across it using
    # data from BOTH sides. Fast and useful, but an interpolation, not a
    # counterfactual forecast. The docstring says so, and so do we.
    BstsNx.CausalImpact.estimate_from_filter(
      observations,
      Enum.to_list(96..143),   # 0-based intervention indices, not period tuples
      q: 0.8, r: 16.0, x0: 84.0, p0: 10.0
    )
    """
  end
end
