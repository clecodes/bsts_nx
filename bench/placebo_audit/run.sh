#!/usr/bin/env bash
# Runs the placebo audit in parallel shards and prints the report.
#
#   bash bench/placebo_audit/run.sh [shards]      # default 3; about 5 minutes
#
# Uses the test environment only because that is where EXLA is usually built.
set -euo pipefail

shards=${1:-3}
cd "$(dirname "$0")/../.."
export MIX_ENV=${MIX_ENV:-test}
out=bench/results/$(date +%F)-placebo-audit.jsonl
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

mix compile
pids=()
for ((i = 0; i < shards; i++)); do
  PA_SHARD=$i/$shards mix run --no-compile bench/placebo_audit/audit.exs > "$work/$i.jsonl" &
  pids+=($!)
done
# Waiting on each one makes a failed shard stop the script.
for pid in "${pids[@]}"; do wait "$pid"; done

cat "$work"/*.jsonl | grep '^{' | sort > "$out"
mix run --no-compile bench/placebo_audit/report.exs "$out"
