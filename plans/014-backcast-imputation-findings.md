# Plan 014 findings: a public backcast / missing-data imputation API

Spike status: **feasible**. This document is the design recommendation; the
prototype (`lib/bsts_nx/imputer.ex`, `@moduledoc false`) is evidence, not the
product.

## 1. Feasibility

Yes — the existing compiled filter + RTS smoother correctly imputes interior
gaps with a finite, well-behaved value and a positive, finite uncertainty.

**Step 1 (premise check)**: local-level model (`f=1.0, h=1.0, q=1.0, r=1.0`,
`x0=1.0, p0=1.0`) over `[1.0, 2.0, NaN, 4.0, 5.0]`:

- Smoothed states: `[1.4557, 2.1392, 2.9620, 3.7848, 4.3924]`
- Smoothed value at the gap (index 2): **2.9620**, finite, close to the true
  ramp value 3.0.

**Step 3 (prototype feasibility test)**: ramp `[1.0, 2.0, 3.0, nil, 5.0, 6.0, 7.0]`
with `f=1.0, h=1.0, q=1.0, r=0.25`:

- Gap row (index 3, true value 4.0): `imputed = 3.999664882565276`,
  `std = 0.923886166962934`.
- Both feasibility tests pass (`mix test test/imputer_prototype_test.exs` →
  2 tests, 0 failures). No deviation from the plan's tolerances was needed —
  the ramp estimate landed within 0.001 of the true value, well inside the
  `assert_in_delta ..., 4.0, 1.0` bound.

Conclusion: `KalmanFilter.filter_defn/7` does prediction-only at NaN positions
(no update step), and `Smoother.rts_defn/4` backfills those positions with a
finite, plausible smoothed estimate plus propagated uncertainty. The premise
holds — a public imputation API is a thin wrapper over machinery that already
works.

## 2. API home

**Recommendation: a new public `BstsNx.Imputer` module**, not a
`Forecaster.backfill/2` method and not a bare `Smoother` convenience.

Rationale:
- `Forecaster` is framed around forward extrapolation (`fit` + `predict`
  beyond the observed range) with a component-decomposition mental model;
  bolting "fill gaps in the middle of history" onto it conflates two
  different user intents even though the underlying math overlaps.
- A raw `Smoother` convenience would leak Kalman/RTS vocabulary (states,
  `P` matrices) into what should be a data-cleaning-oriented interface for
  users who think in "my series has gaps" terms, not "state-space" terms.
- A dedicated `BstsNx.Imputer` mirrors the existing `Applications.*` /
  top-level-module split: it's not a domain application (no marketing/TV/
  policy framing), but it deserves its own home next to `Forecaster` and
  `CausalImpact` because it's a distinct causal/statistical *task* (fill
  gaps with uncertainty), not a variant of forecasting.

Proposed public signature (evolving the prototype, not copying it verbatim):

```elixir
@spec impute(list(number() | nil), keyword()) :: BstsNx.Imputer.Result.t()
def impute(observations, opts \\ [])
```

with `opts` accepting the same model knobs already used elsewhere in the
library (`:f, :h, :q, :r, :x0, :p0`, plus — once seasonality/regressors are
in scope — the same `:seasonality`/`:regressors`/`:spec` options
`ModelBuilder` already resolves for `Forecaster`, so the API doesn't have to
invent a second model-configuration vocabulary).

Return shape: keep the prototype's "one row per input index" shape, but wrap
it in a small result struct rather than a bare list, so it can carry
model-level metadata (e.g. which `f/h/q/r` were used, count of missing
points) alongside the per-point rows — consistent with how `Forecaster` and
`CausalImpact` return structured summaries rather than raw lists/tuples.

```elixir
%BstsNx.Imputer.Result{
  points: [
    %{index: 0, observed: 1.0, imputed: 1.0, std: 0.31, missing?: false},
    %{index: 1, observed: nil, imputed: 2.96, std: 0.69, missing?: true},
    ...
  ],
  model: %{f: 1.0, h: 1.0, q: 1.0, r: 1.0},
  n_missing: 1
}
```

## 3. Missing-data convention

**Accept `nil` at the public boundary; convert to NaN internally** (as the
prototype already does). This matches the eager-code convention documented
in CLAUDE.md ("Missing data: `nil` in eager code, `NaN` in defn code") and
is the more ergonomic idiom for a user handing in a plain Elixir list built
from, e.g., a CSV with blank cells or an `Enum.map` over nullable DB rows.

Do **not** also accept NaN at the public boundary as a first-class input —
that doubles the missing-data vocabulary a caller has to reason about for no
real benefit (NaN-in-a-list is an unusual thing for a caller to construct by
hand, and `nil` already round-trips cleanly to NaN under the hood). If a
caller already has an `Nx.Tensor` with NaN sentinels (e.g. produced by
another BstsNx call), a single `Nx.Tensor` overload — mirroring
`estimate_from_filter/3`'s `%Nx.Tensor{}` clause, which already treats NaN
as the missing marker — is the right escape hatch, not a second convention
on the list path.

## 4. Uncertainty semantics

**Return observation-space std (`sqrt(h² · P^s + r)`) as the primary,
labelled uncertainty**, not the raw state-space `P^s`.

Rationale: the public API's contract is "here's my observed series, tell me
the missing values in the same units/scale as my data." A user handing in
sensor readings expects uncertainty in sensor-reading units, not in
state-space units that only make sense with the model's `h` in hand. This
also matches what `estimate_from_filter/3` already does for point_sds
(`h_t² · v + r`), so the convention would be consistent across the library's
public-facing outputs.

State-space `P^s` (or the full state vector, for multivariate cases) should
still be available as an *optional* secondary field for advanced callers who
want to inspect the model's internal belief — but observation-space std
should be the default/primary number, and it should be labelled explicitly
(e.g. `std` or `obs_std`, not a bare unlabelled number) so a caller isn't
left guessing which of two plausible "std" definitions they received.

## 5. Generalization (open questions, not work)

- **Structured/`ModelSpec` support**: would require swapping
  `KalmanFilter.filter_defn/7` + `Smoother.rts_defn/4` for
  `GibbsSampler.sample_structured*` (or a structured, non-MCMC filter/smooth
  pass analogous to `filter_defn_multi` + `rts_defn_matrix`) so components
  like seasonality/regression can be composed via `ModelSpec`/`Components`.
  This is a real design fork: the scalar prototype's `f/h/q/r` scalar knobs
  don't generalize to a `ModelSpec`'s block-diagonal `F`/`Q`/`H` without a
  different opts surface (spec-based, like `Forecaster.fit/2` already
  supports via `ModelBuilder`).
- **Multivariate observations**: `Smoother.rts_defn_matrix/4` already exists
  for multi-dimensional state with (currently) scalar observations per
  step — extending to *multivariate observations* (vector `y_t`, not just
  vector state with scalar `y_t`) is a separate, larger gap; nothing in the
  current filter/smoother pair handles that today, so it is out of scope
  for even a first structured `Imputer`.
- **Model selection**: today's prototype requires the caller to hand-supply
  `f/h/q/r`. A production API would likely want to default to (or at least
  offer) the same local-level/local-linear-trend defaults `Forecaster`
  offers, rather than forcing every caller to specify a raw state-space
  model. Left open here — the prototype intentionally keeps this manual per
  the plan's scalar-only, no-`ModelBuilder`-integration scope.

None of the above should block shipping a first, scalar-only public
`Imputer` — they're documented as follow-up scope, mirroring how the plan's
"Maintenance notes" frame the structured/multivariate story as a decision
for the maintainer, not a spike deliverable.

## 6. Code-sharing

**Recommendation: yes, eventually extract a shared private helper — but not
in this spike** (out of scope per the plan; sketched here for the follow-up).

`estimate_from_filter/3` and the prototype both do the same four-step
composition:

1. mask observations to NaN at the relevant indices
   (`mask_observations_at_indices/3` in `causal_impact.ex`, and the
   prototype's inline `Enum.map(fn v -> if is_nil(v), do: nan, else: v * 1.0 end)`)
2. `KalmanFilter.filter_defn/7`
3. `Smoother.rts_defn/4`
4. project smoothed state through `h` to observation space, with std
   `sqrt(h² · P^s + r)`

A private helper such as

```elixir
# sketch only — not built in this spike
defp mask_filter_smooth(obs_tensor, f, h, q, r, x0, p0, missing_indices_or_mask) do
  masked = ...
  {xs, ps} = KalmanFilter.filter_defn(masked, f, h, q, r, x0, p0)
  {sxs, sps} = Smoother.rts_defn(xs, ps, f, q)
  {sxs, sps}  # caller projects through h and picks its own indices
end
```

would let `estimate_from_filter/3` and `Imputer.impute/2` share steps 1–3,
with each caller keeping its own step-4 projection/summary logic (they
differ: `estimate_from_filter/3` only extracts a subset of indices for a
causal-effect summary, `Imputer` returns every index for a fill-the-gaps
summary). This is a genuine seam — worth a maintainer-approved follow-up
plan — but the plan explicitly scopes it out here ("do NOT refactor
`estimate_from_filter/3` to share code with the prototype yet") because
touching `causal_impact.ex` in a spike risks destabilizing tested,
production code paths for a design that hasn't been reviewed yet.
