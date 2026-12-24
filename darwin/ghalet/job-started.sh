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

tmp_base=${GHALET_TMP_BASE:-/var/lib/ghalet-runner/tmp}
case "$tmp_base" in
  /*) ;;
  *) echo "job-started: TMP base must be absolute" >&2; exit 1 ;;
esac
case "$tmp_base" in
  *$'\n'* | *$'\r'*) echo "job-started: TMP base contains a newline" >&2; exit 1 ;;
esac

if command -v sha256sum >/dev/null 2>&1; then
  job_key=$(printf '%s' "$RUNNER_TEMP" | sha256sum | cut -c1-12)
else
  job_key=$(printf '%s' "$RUNNER_TEMP" | shasum -a 256 | cut -c1-12)
fi

umask 077
mkdir -p -- "$RUNNER_TEMP/tmp" "$RUNNER_TEMP/node-compile-cache" "$tmp_base"

link="$tmp_base/$job_key"
if [ -e "$link" ] && [ ! -L "$link" ]; then
  echo "job-started: $link exists and is not a symlink" >&2
  exit 1
fi
if [ -L "$link" ]; then
  rm -f -- "$link"
fi
ln -s -- "$RUNNER_TEMP/tmp" "$link"

# Drop links whose job target is gone even if job-completed did not run.
for stale in "$tmp_base"/*; do
  [ -L "$stale" ] || continue
  [ -e "$stale" ] && continue
  rm -f -- "$stale"
done

{
  printf 'TMPDIR=%s\n' "$link"
  printf 'NODE_COMPILE_CACHE=%s/node-compile-cache\n' "$RUNNER_TEMP"
} >> "$GITHUB_ENV"
