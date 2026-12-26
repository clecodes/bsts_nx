# Release Readiness Plan (First Hex Release)

This plan prepares `bsts_nx` for its first Hex release, `0.6.0`.

## Current Decision

- The owner has approved publishing to public Hex.
- Publishing is done by hand, after review of the release commit. CI and agents do not
  run `mix hex.publish`.

## Phase 1: Stabilize and Validate (Now)

Goal: confidence in quality and compatibility.

- [ ] Keep CI green across supported Elixir/OTP matrix.
- [ ] Keep docs building cleanly (`mix docs`).
- [ ] Keep full test suite green (`mix test`).
- [ ] Confirm no known API-breaking changes are pending.

## Phase 2: Release Artifacts (First Public Version)

Goal: complete release documentation and metadata.

- [ ] Add `CHANGELOG.md` with a `0.6.0` entry.
- [ ] Finalize `mix.exs` package metadata (`description`, `keywords`, links, license).
- [ ] Final README pass (install snippet + realistic examples).
- [ ] Final guide pass (overview/getting-started/module-reference consistency).

## Phase 3: Dry-Run Packaging

Goal: verify package would publish cleanly.

Run locally:

```bash
mix format
mix test
mix docs
mix hex.build
```

Acceptance criteria:

- [ ] No formatting diffs.
- [ ] Tests pass.
- [ ] Docs generate with no warnings.
- [ ] Hex package tarball builds successfully.

## Phase 4: Pre-Release Gating

Goal: explicit go/no-go checkpoint.

- [ ] Decide release version (semver).
- [ ] Confirm release notes/changelog are complete.
- [ ] Tag candidate commit (`vX.Y.Z`) **only after approval**.
- [ ] Reconfirm whether release is public Hex or private org Hex.

## Phase 5: Publish (By Hand, After Review)

Approved by the owner. Run these from the reviewed release commit, following
[the publishing checklist](hex-publishing-checklist.md).

```bash
mix hex.publish
```

## Alternative Distribution

For an unreleased commit, or a private build:

1. Git dependency from a tagged commit:

```elixir
{:bsts_nx, git: "https://github.com/clecodes/bsts_nx.git", tag: "vX.Y.Z"}
```

2. Private Hex org (when ready):
- publish to org repo first,
- validate consumer flow,
- promote to public only when policy/product are ready.

## Owner Notes

- Publishing is approved, and remains a manual step taken after review.
