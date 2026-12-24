#!/bin/bash
# Remove the short TMPDIR symlink created by job-started.sh for this job.
set -euo pipefail

: "${RUNNER_TEMP:?RUNNER_TEMP is required}"
case "$RUNNER_TEMP" in
  /*) ;;
  *) echo "job-completed: RUNNER_TEMP must be absolute" >&2; exit 1 ;;
esac
case "$RUNNER_TEMP" in
  *$'\n'* | *$'\r'*) echo "job-completed: RUNNER_TEMP contains a newline" >&2; exit 1 ;;
esac

tmp_base=${GHALET_TMP_BASE:-/var/lib/ghalet-runner/tmp}
case "$tmp_base" in
  /*) ;;
  *) echo "job-completed: TMP base must be absolute" >&2; exit 1 ;;
esac
case "$tmp_base" in
  *$'\n'* | *$'\r'*) echo "job-completed: TMP base contains a newline" >&2; exit 1 ;;
esac

if [ ! -d "$tmp_base" ]; then
  exit 0
fi

if command -v sha256sum >/dev/null 2>&1; then
  job_key=$(printf '%s' "$RUNNER_TEMP" | sha256sum | cut -c1-12)
else
  job_key=$(printf '%s' "$RUNNER_TEMP" | shasum -a 256 | cut -c1-12)
fi

link="$tmp_base/$job_key"
if [ -L "$link" ] && [ "$(readlink "$link")" = "$RUNNER_TEMP/tmp" ]; then
  rm -f -- "$link"
fi
