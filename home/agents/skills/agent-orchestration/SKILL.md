---
name: agent-orchestration
description: Explicit-invocation only. Use only when the user or an authorized caller explicitly requests the agent-orchestration workflow for implementation and review in T3 or Rex.
---

# Agent Orchestration

Use this workflow only when the user or an authorized caller explicitly requests
it. Do not activate it automatically when the user uses Claude, Codex, Pi, or
DSH directly and interactively, or merely because a request arrives through a
particular runtime.

After activation, follow this shared core and read only the playbook for the
current runtime:

- [T3](playbooks/t3.md)
- [Rex](playbooks/rex.md)

## Worktrees and PR boundaries

The requester starts one agent in the original checkout and leaves the division
of work to the agents. The agents doing the work decide PR boundaries and
whether to create derived or stacked PRs. Create worktrees when needed with
`wt switch -c <branch>`, or `wt switch -c <branch> --base <parent-branch>` for
a derived or stacked PR. A derived or stacked PR is an exception to the default
rule of branching from the repository's default branch.

Do not edit files in the original checkout. Remove a worktree with
`wt remove <branch>` when it is no longer needed.

## Roles

- **Orchestrator:** decides the PR split, creates worktrees with `wt`, starts
  implementers and reviewers, collects their results, and reports once to the
  requester.
- **Implementer:** works in the assigned worktree and fixes issues found in
  review.
- **Reviewer:** performs a blinded review.

Give each child only the instructions needed for its role, including the
confirmed authorizations and prohibitions. Implementers and reviewers follow
their briefs and do not start additional orchestration.

## Blinded Review

Start a fresh thread or session for each PR, without inheriting the parent's
context. Give the reviewer only the repository, PR number, base and head SHAs,
the original requirements, and the review criteria, along with the blinded
review instructions below.

Tell the reviewer to read the diff and run tests itself, and not to read the PR
body, PR comments, commit message explanations, or implementation reports.

The orchestrator knows the implementation history. Do not include that history
in the reviewer prompt. For a re-review, use a fresh context and rewrite any
previous findings as checks to perform, without passing along the
implementer's explanation of the fixes.

## Model Routing

The user maintains this table. The orchestrator follows it by default; a request
may override the models for that task. Prefer Claude for implementation because
its quota currently has more room. Use Codex Sol for implementation and Codex
Astra for reviewing complex features.

| Role | T3 provider (`instanceId`) | Model | Rex command |
|---|---|---|---|
| Implementation (preferred) | `claudeAgent` | `claude-opus-5-6` or `claude-fable-5-2` | `claude --model claude-opus-5-6` or `claude --model claude-fable-5-2` |
| Implementation (alternative) | `codex` | `gpt-6.2-sol` | `codex -m gpt-6.2-sol` |
| Review of complex features | `codex` | `gpt-6.3-astra` | `codex -m gpt-6.3-astra` |
