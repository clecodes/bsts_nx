defmodule BstsSiteWeb.StartLive do
  @moduledoc """
  Get started: install, a sixty-second quick start, the which-question →
  which-module decision table, and where to go deeper. Static and
  terminal-quiet. No demos run here.
  """
  use BstsSiteWeb, :live_view

  # Every row verified against lib/bsts_nx/: modules and arities exist.
  @decision_table [
    {"Did a change work at the places that got it?", "PlaceStudy",
     "plan/2 before, estimate/2 after"},
    {"Did something make a difference, and how much?", "CausalImpact",
     "estimate/4 or estimate_structured/5"},
    {"Same question, simpler settings", "InterventionAnalysis", "analyze/3"},
    {"Did the ads bring in more orders?", "Applications.MarketingLift", "measure_lift/3"},
    {"Did a new rule or law change anything?", "Applications.PolicyEvaluator", "evaluate/3"},
    {"Which TV ad brought in the most visitors?", "Applications.TVAttribution", "attribute/3"},
    {"How much should we order?", "Applications.DemandForecaster", "forecast/2 + safety_stock/2"},
    {"What will the next few days or weeks look like?", "Forecaster", "fit_predict/3"},
    {"Is this number unusual?", "Applications.AnomalyDetector", "fit/2 + score/2"},
    {"How much did all the ads do, and which did what?", "Pipeline", "run/6"},
    {"Can I trust these results?", "Validation", "assess/1"}
  ]

  @impl true
  def mount(_params, _session, socket) do
    {:ok, assign(socket, page_title: "For programmers")}
  end

  @impl true
  def render(assigns) do
    assigns =
      assign(assigns,
        hex_published: Application.get_env(:bsts_site, :hex_published),
        github_url: Application.get_env(:bsts_site, :github_url),
        decision_table: @decision_table
      )

    ~H"""
    <Layouts.app flash={@flash} track={:start}>
      <div class="mx-auto max-w-3xl">
        <.section_heading level={1} eyebrow="For programmers" title="Install it and try it">
          BstsNx is a library for Elixir. Everything on this site is a function you can call from
          your own code. This page is written for programmers. If you want to know what BstsNx does, <.link
            navigate={~p"/"}
            class="underline underline-offset-4 text-(--color-model) hover:text-(--color-ink)"
          >start with the coffee shop</.link>.
        </.section_heading>

        <section class="mt-8">
          <h3 class="font-display text-xl font-bold">1 · Install</h3>
          <%= if @hex_published do %>
            <p class="report-prose mt-2 text-sm text-(--color-ink-soft)">
              Add the dependency to your <code>mix.exs</code>:
            </p>
            <div class="code-block mt-3">
              <pre><code>{hex_snippet()}</code></pre>
            </div>
          <% else %>
            <p class="report-prose mt-2 text-sm text-(--color-ink-soft)">
              Hex publishing is in progress. Until it lands, use the git dependency form in
              your <code>mix.exs</code>:
            </p>
            <div class="code-block mt-3">
              <pre><code>{git_snippet(@github_url)}</code></pre>
            </div>
            <p
              :if={is_nil(@github_url)}
              class="mt-2 font-data text-xs text-(--color-ink-faint)"
            >
              The public source link is coming. Swap in the repository URL when it's
              announced.
            </p>
          <% end %>

          <h4 class="font-data mt-5 text-xs uppercase tracking-wider text-(--color-ink-soft)">
            Requirements
          </h4>
          <ul class="report-prose mt-2 list-disc space-y-1 pl-4 text-sm text-(--color-ink-soft)">
            <li>Elixir <code>~> 1.19</code></li>
            <li><code>nx ~> 1.1</code>, the core numerical dependency</li>
            <li>
              Optional, for speed: <code>exla ~> 1.1</code>
              (JIT compilation) and <code>emlx ~> 0.6.0</code> (MLX-backed execution)
            </li>
          </ul>
          <p class="report-prose mt-2 text-sm text-(--color-ink-soft)">
            If your app or <code>Mix.install/2</code>
            script asks for a version of <code>nx</code> below 1.1, as many older examples do,
            installing will fail. Move everything to Nx 1.1.
          </p>
        </section>

        <section class="mt-10">
          <h3 class="font-display text-xl font-bold">2 · Try it</h3>
          <p class="report-prose mt-2 text-sm text-(--color-ink-soft)">
            To ask "did it work?", give <code>CausalImpact.estimate/4</code> your numbers and two
            periods: before the change and after it. Days count from 1 and both ends are included.
            It learns from the first period, predicts the second, and measures the difference. With
            a fixed <code>seed</code> you get the same answer every time.
          </p>
          <div class="code-block mt-3">
            <pre><code>{causal_impact_snippet()}</code></pre>
          </div>
          <p class="report-prose mt-4 text-sm text-(--color-ink-soft)">
            You can also use the building blocks directly. This is a Kalman filter on a local-level model.
            Seven arguments: observations, then F, H, Q, R, and the initial state and
            covariance. It returns one <code>{"{state, covariance}"}</code> pair per
            observation.
          </p>
          <div class="code-block mt-3">
            <pre><code>{kalman_snippet()}</code></pre>
          </div>
        </section>

        <section class="mt-10">
          <h3 class="font-display text-xl font-bold">3 · Find the right module</h3>
          <p class="report-prose mt-2 text-sm text-(--color-ink-soft)">
            Start from your question. All modules are under <code>BstsNx.</code>
          </p>
          <div class="mt-4 overflow-x-auto rounded-md border border-(--color-grid)">
            <table class="w-full text-left text-sm">
              <thead>
                <tr class="border-b border-(--color-grid) bg-(--color-paper-raised)">
                  <th class="px-4 py-2.5 font-data text-[0.65rem] font-medium uppercase tracking-wider text-(--color-ink-faint)">
                    Your question
                  </th>
                  <th class="px-4 py-2.5 font-data text-[0.65rem] font-medium uppercase tracking-wider text-(--color-ink-faint)">
                    Module
                  </th>
                  <th class="px-4 py-2.5 font-data text-[0.65rem] font-medium uppercase tracking-wider text-(--color-ink-faint)">
                    Key function
                  </th>
                </tr>
              </thead>
              <tbody>
                <tr
                  :for={{question, module, fun} <- @decision_table}
                  class="border-b border-(--color-grid) last:border-b-0"
                >
                  <td class="px-4 py-2.5 text-(--color-ink)">{question}</td>
                  <td class="px-4 py-2.5 font-data text-xs text-(--color-ink-soft)">{module}</td>
                  <td class="px-4 py-2.5 font-data text-xs text-(--color-ink-soft)">{fun}</td>
                </tr>
              </tbody>
            </table>
          </div>
          <p class="report-prose mt-3 text-sm text-(--color-ink-soft)">
            <code>SpotAttributor</code>
            shares out credit when time windows overlap. It uses <code>ShapleyAllocator</code>, which
            is exact for small groups and approximate (Monte Carlo) for large ones.
          </p>
        </section>

        <section class="mt-10">
          <h3 class="font-display text-xl font-bold">4 · Learn more</h3>
          <div class="report-prose mt-2 space-y-3 text-sm text-(--color-ink-soft)">
            <p>
              The repository has two Livebooks, which are documents with code you can run:
            </p>
            <ul class="list-disc space-y-2 pl-4">
              <li>
                <strong>From noisy data to causal claims</strong>
                (<code>livebooks/bsts_nx_guide.livemd</code>) covers the full arc: synthetic data,
                Kalman filtering, Gibbs sampling, causal impact, attribution, validation.
              </li>
              <li>
                <strong>BSTS for web engineers</strong>
                (<code>livebooks/bsts_nx_statistical_journey.livemd</code>) builds up the same
                method from examples web engineers know, such as requests and response times.
              </li>
            </ul>
            <p>
              The library runs anywhere Elixir runs, using the pure-Elixir <code>Nx.BinaryBackend</code>. To make it faster, install EXLA and set it as the
              default:
            </p>
          </div>
          <div class="code-block mt-3">
            <pre><code>config :nx, :default_backend, EXLA.Backend</code></pre>
          </div>
          <p class="report-prose mt-4 text-sm text-(--color-ink-soft)">
            BstsNx is an early version (v{BstsSite.library_version()}), checked against the R packages
            <code>bsts</code>
            and <code>CausalImpact</code>. License: <strong>LGPL-2.1-only</strong>. <.link
              navigate={~p"/trust/honesty"}
              class="underline underline-offset-4 text-(--color-model) hover:text-(--color-ink)"
            >See what is slow or missing</.link>.
          </p>
        </section>

        <div class="mt-10 grid gap-4 md:grid-cols-3">
          <.cross_link navigate={~p"/demos"} eyebrow="Examples" title="Seven questions it can answer">
            Each page shows the code behind it.
          </.cross_link>
          <.cross_link
            navigate={~p"/engine"}
            eyebrow="How it works"
            title="The method in six steps"
          >
            In everyday words, with the technical terms listed on each page.
          </.cross_link>
          <.cross_link
            navigate={~p"/speed"}
            eyebrow="Speed"
            title="The quick way and the thorough way"
          >
            Which calls are fast enough for a web request, and which belong in a background job.
          </.cross_link>
        </div>
      </div>
    </Layouts.app>
    """
  end

  # -- Install snippets (config-dependent) ------------------------------------

  defp hex_snippet do
    """
    def deps do
      [
        {:bsts_nx, "#{BstsSite.library_requirement()}"}
      ]
    end
    """
  end

  defp git_snippet(nil) do
    ~S"""
    def deps do
      [
        {:bsts_nx, git: "<repo-url>"}
      ]
    end
    """
  end

  defp git_snippet(github_url) do
    """
    def deps do
      [
        {:bsts_nx, git: "#{github_url}"}
      ]
    end
    """
  end

  # -- Quick-start snippets (mirrors the README; verified against lib) --------

  defp kalman_snippet do
    ~S"""
    obs = [1.0, 2.0, 3.0]

    {xs, _ps} =
      BstsNx.KalmanFilter.filter(obs, 1.0, 1.0, 1.0, 1.0, 0.0, 1.0)
      |> Enum.unzip()

    Enum.map(xs, &Nx.to_number/1)
    #=> [0.666..., 1.5, 2.428...]
    """
  end

  defp causal_impact_snippet do
    ~S"""
    pre = Enum.map(1..60, fn _ -> 50.0 + :rand.normal() * 5 end)
    post = Enum.map(1..30, fn _ -> 60.0 + :rand.normal() * 5 end)
    obs = pre ++ post

    result =
      BstsNx.CausalImpact.estimate(obs, {1, 60}, {61, 90},
        num_samples: 100,
        burn_in: 50,
        seed: 42
      )

    summary = BstsNx.CausalImpact.summary(result)
    summary.cumulative_effect
    #=> %{mean: ..., sd: ..., lower: ..., upper: ...}
    """
  end
end
