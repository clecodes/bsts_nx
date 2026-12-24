#!/usr/bin/env bash
# Times the seat belt analysis on two commits: once on the older one, then once
# plus 29 fake-date checks on the newer one. Prints one JSON object per analysis.
# The older commit needs about 35 minutes for its single answer.
#
#   bash bench/seat_belt_law/run.sh > results.jsonl
#   bash bench/seat_belt_law/run.sh <before> <after> > results.jsonl
set -euo pipefail

before=${1:-fbd7208}
after=${2:-ccc44eb}
here=$(cd "$(dirname "$0")" && pwd)
scripts=$here/../before_after
source "$scripts/checkouts.sh"

# analyse <side> [VAR=value ...]
analyse() {
  local side=$1
  shift
  (cd "$work/$side" && env "$@" mix run "$here/analysis.exs" |
    { grep '^{' || true; } | sed "s/^{/{\"side\":\"$side\",/")
}

# One at a time: they would slow each other down.
# The short EXLA runs go first, so that a problem shows up early.
analyse before SB_EXLA=1 SB_CHECKS=0
analyse after SB_EXLA=1 SB_CHECKS=0
analyse before SB_CHECKS=0
analyse after
