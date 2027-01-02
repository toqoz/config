#!/usr/bin/env bash
# Update flake.lock and local package pins in a temporary worktree and open a
# pull request. Runs weekly under launchd on remilis.
set -euo pipefail

REPO_ROOT=@repoRoot@
NODE=@node@
BRANCH_PREFIX="chore/update-inputs"

if [ ! -d "$REPO_ROOT/.git" ]; then
  echo "update-inputs: $REPO_ROOT is not a git checkout" >&2
  exit 1
fi

cd "$REPO_ROOT"
git fetch --quiet origin +refs/heads/main:refs/remotes/origin/main

if ! git diff --quiet || ! git diff --cached --quiet; then
  echo "update-inputs: working tree is dirty; refusing to run" >&2
  exit 1
fi

cache="$REPO_ROOT/.agents/cache"
mkdir -p "$cache"
worktree=$(mktemp -d "$cache/update-inputs.XXXXXX")
branch="$BRANCH_PREFIX-$(date -u +%Y%m%d-%H%M%S)"
cleanup() {
  git -C "$REPO_ROOT" worktree remove --force "$worktree" >/dev/null 2>&1 || true
  git -C "$REPO_ROOT" branch -D "$branch" >/dev/null 2>&1 || true
  rm -rf "$worktree"
}
trap cleanup EXIT

git worktree add --quiet -b "$branch" "$worktree" origin/main
(
  cd "$worktree"
  nix flake update
  "$NODE" scripts/update-packages.mts
  if git diff --quiet; then
    echo "update-inputs: no changes"
    exit 0
  fi
  nix flake check --no-build
  "$NODE" --test t/update-packages.test.mts
  git add -A
  git commit -m "chore: update inputs"
  git push --quiet -u origin "$branch"
  gh pr create --repo toqoz/config --base main --head "$branch" \
    --title "chore: update inputs" \
    --body "Weekly update of flake.lock and local package pins."
)
