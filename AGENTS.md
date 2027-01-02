# toqoz/config

This repo manages the machine environment with Nix, nix-darwin, and Home Manager.

## Editing Guide

Each tool's module owns its packages and settings. Host entry points select modules:

- `home/dev.nix` — shared development profile for remilis and forge01
- `home/linux-base.nix` — shared Home Manager profile for Linux hosts
- `hosts/<host>/default.nix` — host username plus its system and Home Manager modules
- `darwin/base.nix` — shared Darwin module list for remilis and forge01; builder01 leaves it out, so that no apps or secrets reach it
- `darwin/apps/<app>.nix` — GUI app installation, settings, and app registration
- `nixos/base.nix` — shared NixOS system settings for Linux hosts
- `nixos/<module>/` — NixOS service modules, imported by Linux hosts such as ras01
- `packages/` — custom Nix packages

Add shared tools through `home/dev.nix`; keep host-specific additions in the host's import list or package module. Reuse tool modules rather than copying their settings between hosts.

| Change | Edit |
|---|---|
| zsh init, aliases, env vars, history | `home/zsh/default.nix` |
| git global config | `home/git.nix` |
| ras01 user tooling (git, gh, ghq) | `home/linux-base.nix`, `hosts/ras01/home.nix` |
| ras01 system settings (direnv, nix features) | `hosts/ras01/system.nix`, `nixos/base.nix` |
| Which GitHub account git and gh use for a repository | `home/git-identities/`; files are written by `scripts/install-git-identity.sh` |
| ras01 git identities (sops contexts) | `nixos/git-identities/`, enabled in `hosts/ras01/system.nix` |
| Neovim packages, LSPs, extra tools | `home/neovim/default.nix` |
| Shared CLI tools / remilis-only CLI tools | `home/dev.nix` / `home/packages.nix` |
| Docker on remilis and forge01 (Colima VM, docker CLI) | `home/colima.nix`, sizes in `hosts/remilis/default.nix` |
| Claude Code settings and permissions | `home/agents/claude-code/` |
| Shared MCP server definitions | `home/agents/mcp.nix`, imported only by remilis |
| Codex settings, instructions, rules | `home/agents/codex/` |
| Shared agent instructions | `home/agents/AGENTS.md` |
| Agent skills | `home/agents/skills/<skill-name>/SKILL.md` |
| One-time machine setup scripts | `scripts/setup/` |
| ras01 object storage buckets, IAM users, policies | `hosts/ras01/object-storage.nix` (module: `nixos/object-storage/`) |
| ras01 published object directory over tailnet HTTPS | `hosts/ras01/system.nix` (module: `nixos/tailscale-serve/`) |
| otel-lgtm stack and quota API on harbor01 | `nixos/otel-lgtm/`, enabled in `hosts/harbor01/otel-lgtm/` |
| Tailnet policy and settings | `tailnet/` (`nix run .#tailnet-validate|plan|apply`) |
| quota collectors on remilis and forge01 | `home/quota-dashboard/` |
| Shared host, port, and object-storage facts | `vars/default.nix` |
| harbor01 GitHub gateway policy (accounts, rules) | `hosts/harbor01/clawpatrol/gateway.hcl`, with a case in `checks/harbor01-clawpatrol.nix` (module: `nixos/clawpatrol/`) |
| gh and git wrappers that use the gateway (remilis, forge01) | `home/github-gateway/` |
| forge01 on-demand deploy job (launchd, `deploy` account, Full Disk Access launcher) | `darwin/deploy/` (scripts: `scripts/nix-deploy-run.sh`, `scripts/deploy-darwin.sh`) |
| forge01 GitHub Actions runner VM (Lima template, ghalet version) | `darwin/ghalet/` (operations: `darwin/ghalet/README.md`) |
| builder01 GitHub Actions runner (ghalet without a VM, controller and job accounts) | `hosts/builder01/` (operations: `hosts/builder01/README.md`), scripts: `hosts/builder01/scripts/`, ghalet version in `packages/ghalet.nix` |

## Workspace Context

Work in the existing checkout by default. This repository does not
require a worktree or confirmation before working in the primary checkout.
Inspect the working tree first and preserve unrelated changes.

Run builds and checks directly through the agent's command tool; no tmux
session is required. `nix run .#build-<host>` builds without activating.
Leave `nix run .#switch-<host>` and `nix run .#deploy-<host>` to the user: they
change a live machine. Switch should be run from `main` after changes are
committed or merged; deploy applies whatever GitHub's `main` holds. The same
goes for starting the `net.toqoz.nix-deploy` launchd job on forge01.

## Pre-commit Gate

Before committing from this workspace, verify the change:

- `nix run .#build-<host>` — builds the target nix-darwin configuration without activating (`remilis`, `forge01`, or `builder01`).
- `nix flake check` — evaluates the flake.
- `node --test t/*.test.mts` — runs repo-level tests (plus any skill-local
  `*.test.ts` relevant to the change).

A green build + flake check is the bar for committing. Activation-only
failures that surface during `switch` are an accepted gap, caught
after committing or merging on `main`.

## Tests for Testable Code

For shell scripts under `scripts/` and skill `scripts/`, and any other
behavior that can be exercised in isolation, prefer adding tests over
relying on manual verification alone. Place repo-wide tests in `t/`
(`node --test t/*.test.mts`); co-locate skill-internal tests next to the
code they cover.

For declarative configuration, test important invariants and observable
behavior rather than duplicating package or app inventories. Prefer evaluation
and builds for ordinary configuration changes; add assertions when they
protect a meaningful cross-module or safety constraint.
