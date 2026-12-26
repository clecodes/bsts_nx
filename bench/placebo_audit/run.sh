#!/usr/bin/env bash
# Runs the placebo audit, or its confirmation, in parallel shards and prints the
# report. Takes about 10 minutes.
#
#   bash bench/placebo_audit/run.sh [audit|confirm] [shards]
#
# PA_DATA=series.csv with `confirm` runs the comparison on the audit's own data,
# where the fix was developed.
#
# Uses the test environment only because that is where EXLA is usually built.
set -euo pipefail

mode=${1:-audit}
shards=${2:-3}
case $mode in
  audit) script=audit.exs report=report.exs name=placebo-audit ;;
  confirm) script=confirm.exs report=confirm_report.exs name=placebo-confirmation ;;
  *) echo "usage: run.sh [audit|confirm] [shards]" >&2; exit 2 ;;
esac
if [[ $mode == confirm && ${PA_DATA:-confirm.csv} != confirm.csv ]]; then
  name=$name-on-${PA_DATA%.csv}
fi

cd "$(dirname "$0")/../.."
export MIX_ENV=${MIX_ENV:-test}
out=bench/results/$(date +%F)-$name.jsonl
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

mix compile
pids=()
for ((i = 0; i < shards; i++)); do
  PA_SHARD=$i/$shards mix run --no-compile "bench/placebo_audit/$script" > "$work/$i.jsonl" &
  pids+=($!)
done
# Waiting on each one makes a failed shard stop the script.
for pid in "${pids[@]}"; do wait "$pid"; done

cat "$work"/*.jsonl | grep '^{' | sort > "$out"
mix run --no-compile "bench/placebo_audit/$report" "$out"
