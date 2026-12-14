#!/usr/bin/env bash
# Uses a new temporary database; never touches a user's queue.
set -euo pipefail
cd "$(dirname "$0")/.."
tmpdir=$(mktemp -d)
trap 'rm -rf "$tmpdir"' EXIT
q() { ./build/cobqueue "$@" --db "$tmpdir/demo.db"; }
q init
q enqueue --name fechamento --items 8 --priority 90 --fail-until 1 --fail-at 4 --retry-base 1
q enqueue --name relatorio --items 5 --priority 10
q worker --once || { rc=$?; if [ "$rc" -ne 3 ]; then exit "$rc"; fi; }
q list
sleep 2
q worker --drain
q list
q history --id 1
q queues
q doctor
q purge --older-than-days 30 --dry-run
