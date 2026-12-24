# Sourced by the benchmark scripts. Needs $before, $after and $scripts. Checks out
# and builds both commits in $work/before and $work/after, and removes them on exit.
repo=$(git -C "$scripts" rev-parse --show-toplevel)
work=$(mktemp -d)
export MIX_ENV=dev

cleanup() {
  for side in before after; do
    git -C "$repo" worktree remove --force "$work/$side" 2>/dev/null || true
  done
  rm -rf "$work"
}
trap cleanup EXIT

build() {
  (cd "$work/$1" && mix deps.get && mix compile) >"$work/$1.log" 2>&1 ||
    { tail -40 "$work/$1.log" >&2; return 1; }
}

git -C "$repo" worktree add --quiet --detach "$work/before" "$before"
git -C "$repo" worktree add --quiet --detach "$work/after" "$after"
build before & build_before=$!
build after & build_after=$!
wait "$build_before"
wait "$build_after"
