#!/bin/bash
# GitHub expands these paths per job; runner.env only selects this hook.
set -euo pipefail

: "${RUNNER_TEMP:?RUNNER_TEMP is required}"
: "${GITHUB_ENV:?GITHUB_ENV is required}"
case "$RUNNER_TEMP" in
  /*) ;;
  *) echo "job-started: RUNNER_TEMP must be absolute" >&2; exit 1 ;;
esac
case "$RUNNER_TEMP" in
  *$'\n'* | *$'\r'*) echo "job-started: RUNNER_TEMP contains a newline" >&2; exit 1 ;;
esac

umask 077
mkdir -p -- "$RUNNER_TEMP/tmp" "$RUNNER_TEMP/node-compile-cache"
{
  printf 'TMPDIR=%s/tmp\n' "$RUNNER_TEMP"
  printf 'NODE_COMPILE_CACHE=%s/node-compile-cache\n' "$RUNNER_TEMP"
} >> "$GITHUB_ENV"
