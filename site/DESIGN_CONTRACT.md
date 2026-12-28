# BstsNx Showcase Site: Build Contract

Read this in full before writing any code. It is the binding contract for every
page on this site. The reference implementation is the hub:
`lib/bsts_site_web/live/hub_live.ex` + `lib/bsts_site/demos/hero.ex` +
`lib/bsts_site/demos/scenarios.ex`. Mirror its structure exactly.

## The reader

A curious person who finished high school and has no training in math,
statistics or programming. Nobody should need a technical word to follow a
page. Every page starts simple and gets more detailed as you scroll:

1. **Explain it like I'm 5.** The opening says what happened, to whom, in
   everyday words. "A coffee shop puts up a new sign."
2. **Explain it like I'm 15.** The chart, the controls and the answer, then a
   section called "A bit more detail" on how it works.
3. **Clearly labeled.** `<.expert_terms>` ("What the experts call it") matches
   each plain phrase to its technical name. The code comes last, under "For
   programmers".

## The story (why every page exists)

One question: **"The numbers changed. Did you cause it, or was it luck?"**
One method: **learn what's normal → predict → compare.**
One recurring device: **the real answer.** We made up the data in every demo, so
we know the real answer. The demo estimates first, then the visitor clicks
"Show the real answer" and sees whether BstsNx got it right.
One proof device: **the time label** under each figure (`exec_badge`), from the
library's own `execution.elapsed_ms`: "calculated just now in N ms" or
"calculated earlier in N ms, saved". The method name is in its tooltip.
Nothing on this site is a screenshot.

## Page anatomy (required, in order)

1. `<Layouts.app flash={@flash} track={:questions|:engine|:trust|:speed|:start}>`
2. `<.section_heading level={1} eyebrow="..." title="...">` for the page's
   primary heading; nested sections keep the default `level={2}`. Eyebrow is
   the section or step label. The body tells the story in 2 to 4 short
   sentences of everyday words, and says that the data is made up.
3. Controls (sliders/selects in a `phx-change` form) where interactive.
   A page never opens on an empty chart and a "Run" button. Instant pages
   compute their default in `mount/3` through `DefaultCache.get/2`. Sampling
   pages call `AsyncDemo.open_with_default/3` in `mount/3`: it serves the
   cached default result, or starts the page's ordinary limiter-gated run and
   caches the outcome. Expose the default fit as a public `default_fit/0` and
   add it to `default_fits/0` in `application.ex` so boot warm-up primes it.
   The "Run" button stays for re-running after a control changes.
4. `<.figure no="1" caption="..." execution={...}>` wrapping a chart component.
   Number figures sequentially per page ("1", "2", ...). It is shown as "Chart 1". The caption
   says what the lines are, in plain words. Add `<:legend>` with `<.swatch>` entries.
5. `<.verdict_card>`: the plain-language answer with stats.
6. `<.reveal_truth>` where we know the real answer. After the reveal, draw it on
   the figures themselves in `:truth` green, not only in the answer-key text.
7. "A bit more detail", then `<.expert_terms>` with one `<:term name="...">` per
   technical name.
8. `<.under_the_hood code={...}>`: the REAL library calls the page runs,
   kept as a `code_snippet/0` function in the page's demo module, adjacent to
   the code it mirrors so it cannot drift.
9. Cross-links: 1-3 `<.cross_link>` cards to related pages
   (demo -> the engine chapter that powers it; engine -> the trust page that
   stress-tests it; everything may link to `/speed` when latency is the point).
10. `<.mantra active={:decompose|:project|:compare}>` near the heading on engine
   pages (shown as "1. Learn what's normal", "2. Predict", "3. Compare"); optional elsewhere.

## Module layout

- Statistical logic: `lib/bsts_site/demos/<name>.ex`: a module like
  `BstsSite.Demos.Hero`: pure functions, deterministic seeds, returns plain
  maps with everything the LiveView needs (series as lists of floats, truth,
  execution metadata, verdict inputs). NO Phoenix imports in these modules.
- Page: `lib/bsts_site_web/live/...`: thin LiveView: mount prepares, events
  re-run, render composes contract components. Keep statistical code out.
- Shared deterministic noise: `BstsSite.Demos.Scenarios.noise/3` (do not edit
  `scenarios.ex`; put new generators in your own demo module).

## Design system laws

The physical scene is a clear report printed on cool graph paper, read by
a curious person deciding whether to believe the answers. The site is
light-only by design. Do not add dark-mode treatments unless the product
context changes.

- Use OKLCH tokens from `assets/css/app.css`. Owned code should not introduce
  hard-coded hex or `rgba(0, 0, 0, ...)` colors. If JavaScript needs color, use
  OKLCH values aligned with the CSS tokens, or CSS custom properties when the
  library supports them.
- Keep the semantic color contract strict: ink is observed data, model blue is
  estimates and counterfactuals, lift magenta is effects only, and truth green
  is planted ground truth only. Topbar/loading chrome follows the same model
  blue plus tinted ink system.
- Typography is part of the proof voice: STIX Two Text for display/prose, IBM
  Plex Sans for UI, IBM Plex Mono for data and code. Use the existing font
  classes and keep prose near 65-75ch.
- No side-stripe borders. Quote blocks, callouts, and verdicts use full borders
  with paper/background tints. Never use `border-l-2`, `border-l-4`, or wider
  as a visual accent.
- No gradient text, decorative backdrop blur, glass cards, or hero-metric
  templates. Use solid color, weight, layout, and live computation for emphasis.
- Cards are for figures, cross-links, and framed tools. Do not nest card
  surfaces or turn whole page sections into floating cards.
- Every page has one primary heading: `<.section_heading level={1} ...>` or a
  literal `<h1>`. Nested sections keep the default `level={2}`.
- Every SVG chart call must provide authored `title` and `desc` values. The
  component fallback exists only as a guardrail for missed call sites.
- Touch targets must stay comfortable on coarse pointers. Use the existing
  `.nav-pill`, `.touch-target`, `.btn-sm`, `.select-sm`, and range control
  support rather than shrinking controls.
- Motion must respect `prefers-reduced-motion`. Animate stroke, opacity, color,
  or transform, not layout properties. Avoid `transition-all`.

## Components API (import is automatic via `use BstsSiteWeb, :live_view`)

`BstsSiteWeb.Charts`:
- `<.line_figure id= title= desc= series=[%{points: [float], x_offset: 0, color: :ink|:model|:lift|:truth, dash: bool, width: float, opacity: float, draw: bool}] bands=[%{lower:, upper:, x_offset:, fill: "var(--color-model-band)"|"var(--color-lift-band)"}] vlines=[%{x:, label:}] hlines=[%{y:, label:, color:}] markers=[%{x:, y:, color:, shape: :dot|:x}] y_label= x_label= x_ticks=[{x, "label"}] height=300 width=720 y_domain={min,max}|:auto x_domain={min,max}|:auto />`
  Label both axes. Use `count_ticks(total, step)` when points are day 1, 2, 3, or pass real day names and times.
  Lower `width` (for example 440) when the chart sits in a half-width column, so axis text stays legible.
- `<.bar_figure id= title= desc= items=[%{label:, value:, lower:, upper:, color:}] unit="" height=220 />`
- `<.gantt id= title= desc= rows=[%{id:, start:, stop:, color:}] domain={min,max} x_ticks= height=140 />` (half-open windows)
- `<.matrix_grid id= title= desc= matrix=[[num]] blocks=[%{from:, size:, label:}] />`
- `<.histogram id= title= desc= values=[float] bins=24 vlines=[%{x:, label:, color:}] x_label= height=170 />`

Chart `title` and `desc` feed the SVG accessibility tree. Keep them short,
factual, and aligned with the figure caption. The component fallback is only a
guardrail for missed call sites, not the desired authored state.

Semantic colors are LAW: ink = observed data; `:model` blue = model estimates /
counterfactuals; `:lift` magenta = effects and ONLY effects; `:truth` green =
planted ground truth and ONLY that.

`BstsSiteWeb.Story`: `figure`, `swatch`, `exec_badge`, `verdict_card` (tone:
:lift|:truth|:neutral|:warning, `<:stat label= value= hint=>`), `reveal_truth`
(assigns `revealed` boolean + `event` name, default "reveal_truth"),
`expert_terms` (`<:term name=>`), `under_the_hood`, `mantra`, `cross_link`, `section_heading`, `param_slider`.

## Latency tiers (measured on BinaryBackend: obey strictly)

The site runs EXLA in production (`BSTS_SITE_NX_BACKEND=exla`) and
BinaryBackend in dev and test. Three consequences:

- Timing shown to visitors must be steady-state, not JIT compile time.
  `DefaultCache` runs every default twice under a defn compiler and keeps the
  second run; do not hand-roll this per page.
- Eager, list-based algorithms (`KalmanFilter.filter_with_pred`,
  `Smoother.rts`, `Smoother.simulate_with_key`) are hundreds of milliseconds
  on EXLA's backend and about 1 ms on BinaryBackend. Pages that teach with
  them pin the call with `Nx.with_default_backend(Nx.BinaryBackend, fun)`
  (see `KalmanTuner` and `Hindsight`). Compiled `defn` lanes stay on EXLA.
- A structured `ModelSpec` through the *filter* (`Operational`) is fine live
  with a small state (the hub runs 8 states per slider drag). The ban below is
  on structured *MCMC*. Keep seasonal periods small: a 25-state spec is fast
  on EXLA and tens of seconds on BinaryBackend, where the tests run.

- **Instant (<50 ms)**: Kalman/RTS/FFBS on ≤200 pts, `Operational.prepare+run`,
  `CausalImpact.estimate_from_filter`, AnomalyDetector fit/score, Shapley given
  existing counterfactual, spec composition. Run directly in `handle_event`.
- **Short (0.5–3 s)**: scalar MCMC (`GibbsSampler.sample`,
  `CausalImpact.estimate`, scalar `Forecaster.fit_predict`) at ≤100 samples,
  <=150 points. Use `start_async` + spinner, wrapped in
  `BstsSite.Demos.Limiter.run/1`; on `:busy` show a polite "The server is busy with
  other visitors. Try again in a moment." note (verdict_card tone: :warning).
- **`PlaceStudy.plan` + `estimate`**: no sampling, but they replay every earlier week.
  With 12 places and 574 days they took about 1.5 s together on two schedulers, so they
  use the same `start_async` + `Limiter` lane. The 400-point cap below is for MCMC.
- **`/check` (`PlaceStudy.plan` on a visitor file)**: same lane. 30 places over two years took
  up to 11 s on two schedulers of a laptop, and time grows fast with places, so `PlaceFile` caps both.
  Nothing from the file may reach the disk or the logs: uploads use `MemoryUpload`, events carry
  positions instead of names, and `PlanCheck.run/2` never raises.
- **FORBIDDEN live**: anything with a seasonal/structured ModelSpec through
  MCMC (minutes per run), `seasonality:` options on MCMC paths, num_samples > 100,
  series > 400 points. If a page needs structured-MCMC output, fake nothing:
  use the scalar path or redesign the demo.
- All numeric inputs come from bounded sliders/selects. Clamp server-side
  anyway (see `Hero.clamp/2`). Never allow `num_samples < 2` (NaN summaries).

Async pattern:
```elixir
# Guard first: double-clicks must not start two samplers.
def handle_event("run", _p, %{assigns: %{running: true}} = socket), do: {:noreply, socket}

def handle_event("run", _p, socket) do
  socket = assign(socket, running: true, busy: false, error: nil)
  {:noreply,
   start_async(socket, :fit, fn ->
     case BstsSite.Demos.Limiter.run(fn -> Demo.fit(...) end) do
       {:ok, result} -> result
       :busy -> :busy
     end
   end)}
end

def handle_async(:fit, {:ok, :busy}, socket),
  do: {:noreply, assign(socket, running: false, busy: true, error: nil)}

def handle_async(:fit, {:ok, result}, socket),
  do: {:noreply, assign(socket, running: false, busy: false, error: nil, result: result)}
def handle_async(:fit, {:exit, reason}, socket) do
  Logger.error("async fit failed: #{inspect(reason)}")
  {:noreply, assign(socket, running: false, busy: false, error: "The fit failed. Please try again.")}
end
```

## Library conventions (get these right or the page crashes/lies)

- `pre_period`/`post_period` are **1-based inclusive** tuples; post must
  immediately follow pre. Spot windows are **0-based half-open** maps
  `%{id:, window_start:, window_end:}` **indexed within the post-period**.
- `CausalImpact.estimate_from_filter/3` takes a list of 0-based intervention
  indices (e.g. `Enum.to_list(96..143)`), NOT period tuples. Its baseline is an
  RTS interpolation that HAS SEEN post data. Say that it "fills the gap",
  never that it predicts. The honest fast counterfactual is
  `BstsNx.Operational` with its forecast-first baseline.
- `Operational.run(prepared, obs, spots, return: :lists)` result:
  `summary.baseline` / `summary.actual` are POST-PERIOD-length lists;
  `summary.point_effects.{mean,lower,upper}`, `summary.cumulative_effect.{mean,sd,lower,upper}`,
  `summary.relative_effect.{mean,sd,lower,upper}` (fractions, multiply by 100 for %),
  `counterfactual.{mean,variance}`, `attributions.{attributions,total_lift,total_lift_sd}`,
  `execution.{method_used,elapsed_ms,backend,...}`.
- Verify every other signature against `../lib/bsts_nx/*.ex` BEFORE using it.
  Do not trust your memory of the docs. The module for Shapley is
  `BstsNx.ShapleyAllocator` / `BstsNx.SpotAttributor` (there is no `BstsNx.Shapley`).
- Seed everything (`seed:` opts, `Scenarios.noise/3`). Same inputs → same page.

## Copy voice

Write for the reader above. Short sentences, one idea each.

**Call things what they are.** If something happened on Tuesday at 10 am, write
"Tuesday at 10 am", not "hour 34". If a website got slow, write "slowdown", not
"spike" or "planted anomaly". Every demo is about a named thing (a coffee shop,
a bakery, a town) on named days, with real units (cups, loaves, cm).

| Don't write | Write |
|---|---|
| planted effect, ground truth | the real answer; what the sign really did |
| lift, incremental X | extra customers, extra orders |
| counterfactual, baseline | the prediction without the sign |
| noise, sd | random ups and downs, about ±8 a day |
| 95% interval | likely range (built to hold the real answer about 19 times in 20) |
| the interval straddles zero | Can't tell. This could easily be luck. |
| posterior draws, samples | imagined months, tries |
| fast lane / Bayesian lane | the quick way / the thorough way |
| alpha, z-score | how easily to raise an alarm, how unusual |
| service level | how sure you want to be of not running out |
| spot | Ad A |

The left column is allowed in three places: `<.expert_terms>`, code, and
sections marked "For programmers" (all of `/start`, the second half of
`/trust/honesty`).

Say what a result does and doesn't mean: "can't tell" is not "no effect", and
a clear result is "probably", not "proven". Numbers in copy come from the live
computation, never hardcoded. Sentence case everywhere, US spelling. Never
"blazingly", "powerful", "seamless", "magic". Errors say what to do next. Do not
use em dashes in UI copy or in this contract.

Accuracy guardrails (site-wide law):
1. The library is early-stage (pre-1.0), validated against the R bsts /
   CausalImpact reference stack. Never claim parity with or superiority to them.
2. License is LGPL-2.1-only. Published on Hex. `/start` handles install copy;
   the version shown comes from the library itself, never hardcoded.
3. No fabricated benchmark numbers: performance claims either come from the
   page's own live `execution` metadata or say "measured on this server".
4. Spike-and-slab regression EXISTS (`Components.regression_spec(mode: :spike_and_slab)`,
   `CovariateSelection.select_spike_slab/3`).

## Working rules

- The hub hero is now a trend plus weekly-rhythm model with effect and
  decomposition figures. Other pages keep level-plus-noise data because their
  slow lane is the scalar sampler; do not give them seasonal data.
- Touch ONLY your assigned files. Never edit: contract components
  (`charts.ex`, `story.ex`), layouts, router, `scenarios.ex`, `hero.ex`,
  `hub_live.ex`, `mix.exs`, CSS, or anything in `../lib` (the library is
  READ-ONLY). If a component is missing an ability, work within what exists:
  compose SVG-bearing components you already have; do not invent new shared ones.
- Replace your assigned stub LiveViews entirely (keep module names/routes).
- Verify: from the repo root, run `cd site && mix compile --warnings-as-errors`
  to confirm compilation, then `mix format <your files>` only on your files.
  Do NOT start the phx server (ports collide with other agents); to sanity-check
  runtime behavior of your demo module, use `mix run -e '...'` one-liners.
- Compile lock is shared across agents. If mix appears to hang briefly, it's
  waiting on the lock; let it finish.
