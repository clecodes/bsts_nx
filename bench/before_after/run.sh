#!/usr/bin/env bash
# Compares two commits: speed, accuracy and memory. Prints every raw line, then
# a summary table. Expect 5 to 15 minutes, most of it running the slow calls on the
# older commit. Close other heavy programs first: they distort the ratios.
#
#   bash bench/before_after/run.sh                     # the merge of PRs #13 to #21
#   bash bench/before_after/run.sh <before> <after>    # any two commits
#   ROUNDS=1 bash bench/before_after/run.sh            # quicker, noisier
set -euo pipefail

before=${1:-fbd7208}
after=${2:-ccc44eb}
rounds=${ROUNDS:-3}
scripts=$(cd "$(dirname "$0")" && pwd)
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

# measure <side> <script> [VAR=value]: raw lines, each prefixed with the side.
measure() {
  local side=$1 script=$2
  shift 2
  (cd "$work/$side" && env "$@" mix run "$scripts/$script" 2>"$work/err-$side-$script" |
    { grep -E '^(SPEED|SHAPLEY|CUMULATIVE_SD|MEMORY) ' || true; } | sed "s/^/$side /") ||
    { tail -40 "$work/err-$side-$script" >&2; return 1; }
}

echo "# before $before, after $after, $rounds rounds" | tee "$work/raw"
git -C "$repo" worktree add --quiet --detach "$work/before" "$before"
git -C "$repo" worktree add --quiet --detach "$work/after" "$after"
build before & build_before=$!
build after & build_after=$!
wait "$build_before"
wait "$build_after"

# Never time both sides at once: they would slow each other down.
{
  for ((round = 1; round <= rounds; round++)); do
    for side in before after; do
      measure "$side" speed.exs
      measure "$side" speed.exs BENCH_EXLA=1
    done
  done
} | tee -a "$work/raw"

# These are not timed, so they can share the machine.
measure before accuracy.exs >"$work/accuracy-before" & check_before=$!
measure after accuracy.exs >"$work/accuracy-after" & check_after=$!
measure after memory.exs >"$work/memory" & check_memory=$!
wait "$check_before"
wait "$check_after"
wait "$check_memory"
cat "$work/accuracy-before" "$work/accuracy-after" "$work/memory"

echo
awk '
  $2 == "SPEED" {
    key = $1 SUBSEP $3
    if (!(key in best) || $4 < best[key]) best[key] = $4
    if (!($3 in seen)) { seen[$3] = 1; order[++n] = $3 }
  }
  END {
    printf "%-18s %12s %12s %9s\n", "fastest run", "before ms", "after ms", "faster"
    for (i = 1; i <= n; i++) {
      b = best["before" SUBSEP order[i]]; a = best["after" SUBSEP order[i]]
      if (a > 0) printf "%-18s %12.3f %12.3f %8.1fx\n", order[i], b, a, b / a
    }
  }' "$work/raw"
