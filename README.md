# config

macOS configuration managed with Nix, nix-darwin, and Home Manager, plus one
NixOS host. remilis and forge01 share `home/base.nix`; Linux hosts share the
smaller `home/linux-base.nix`. Host entry points select their additional tools
and apps.

| Host | System | Account | Profile |
| ---- | ------ | ------- | ------- |
| remilis | aarch64-darwin | toqoz | Development and desktop |
| forge01 | aarch64-darwin | agent | Development subset |
| builder01 | aarch64-darwin | steward | GitHub Actions runner for a private repository |
| ras01 | aarch64-linux | nixos | Raspberry Pi 3B running object storage |
| harbor01 | x86_64-linux | nixos | GMKtec G3S with an encrypted disk, running the GitHub gateway and OTel-LGTM stack |

## Set up

One-time work to bring a new machine under this configuration. For routine
updates after that, see [Update](#update).

Every host follows the same six steps below. The per-host sections after
that cover what only some machines need.
builder01 has its own order of steps, in [hosts/builder01/README.md](hosts/builder01/README.md).

1. Install the Xcode Command Line Tools and wait for installation to finish. Homebrew's installer requires the CLT's git, so installing it first keeps the installer from adding it later and re-pointing `xcode-select`.

   ```sh
   xcode-select --install
   ```

2. Clone this repository to this exact path. Activation links tool configurations (zed, rex, starship, and others) straight into the checkout with out-of-store symlinks, so edits apply without a rebuild. Running `switch-<host>` from a remote flake reference works but leaves those symlinks dangling, so always clone first.

   ```sh
   mkdir -p "$HOME/src/github.com/toqoz"
   git clone https://github.com/toqoz/config.git "$HOME/src/github.com/toqoz/config"
   cd "$HOME/src/github.com/toqoz/config"
   ```

3. Install [Homebrew](https://brew.sh/) into `/opt/homebrew`.

   ```sh
   bash scripts/setup/homebrew.sh
   ```

4. Install Xcode from the App Store (Apple ID sign-in required) and wait for installation to finish, then select it, accept its license, and download the iOS platform. Xcode is deliberately managed by hand; see [docs/decisions/010-manual-xcode-install.md](docs/decisions/010-manual-xcode-install.md).

   ```sh
   bash scripts/setup/xcode.sh
   ```

   The script opens the App Store when Xcode is missing. Install Xcode, open it once, then rerun the script to finish the command-line setup.

5. Install Nix with the [NixOS community installer](https://github.com/NixOS/nix-installer).

   ```sh
   bash scripts/setup/nix.sh
   ```

   Open a new terminal before running `nix`, or load the installer's environment in the current shell:

   ```sh
   . /nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh
   ```

   > [!IMPORTANT]
   > The installer adds `!include nix.custom.conf` to `/etc/nix/nix.conf` by default. Do not remove it; this repository's Nix settings are loaded through that include.

6. Back up existing Git, shell, Codex, and skill configuration, then run this Mac's switch app from the integrated `main` checkout, not a worktree. Activation synchronizes skill directories and replaces Codex settings while preserving its `projects` table. **Homebrew activation uninstalls formulae and casks not selected by this host.**

   | Host | Build without activation | Build and apply |
   | ---- | ------------------------ | --------------- |
   | remilis | `nix run .#build-remilis` | `nix run .#switch-remilis` |
   | forge01 | `nix run .#build-forge01` | `nix run .#switch-forge01` |
   | builder01 | `nix run .#build-builder01` | `nix run .#switch-builder01` |

After the first activation, run `asdf install` to install the configured runtimes.

On either host, open a new terminal after activation so new session variables such as `JAVA_HOME` and `ANDROID_NDK_HOME` take effect.
Log into services separately on each Mac. Do not copy tokens, SSH private keys, or Keychain data.

### Set up ras01

From the checkout on ras01, build the NixOS configuration without activation:

```sh
nix run .#build-ras01
```

The app supports `aarch64-linux` and `aarch64-darwin`. Building from a Mac
requires a Linux builder. Pass additional `nix build` options after `--`,
for example `nix run .#build-ras01 -- --dry-run`.

To build and apply the configuration on ras01, run from the integrated
`main` checkout:

```sh
nix run .#switch-ras01
```

This command uses sudo and changes the running system. The switch app is
available on `aarch64-linux`.

### Set up deploys to remilis

Do this once, on remilis.

1. Run `git pull --ff-only` and `nix run .#switch-remilis`.
2. Run `bash scripts/open-nix-deploy-fda.sh`. It opens System Settings > Privacy & Security >
   Full Disk Access and reveals `/Library/PrivilegedHelperTools/net.toqoz.nix-deploy.app` in Finder;
   add that app to the list.
   macOS allows only approved programs to update app bundles, so the job stops before switching without this access.
3. Check that `nix run .#deploy-remilis` asks for Touch ID or the password.
   Coding agents run as `toqoz`, so this prompt, not a passwordless rule, is what keeps them from starting the job.

The job holds its own access, so it no longer depends on the terminal app.
Keep the terminal's Full Disk Access if you still run `switch-remilis` for app-bundle changes.

### Set up deploys to forge01

Do this once, on forge01's screen (Screen Sharing works).

1. Create the account that may start the job. Enter a new random password when asked and keep it in 1Password;
   deploys never use it, and with an empty one any local account could become `deploy`.

   ```sh
   sudo sysadminctl -addUser deploy -fullName "Nix deploy" -home /var/empty -shell /bin/sh -password -
   sudo dscl . -create /Users/deploy IsHidden 1
   ```

2. Run `git pull --ff-only` and `nix run .#switch-forge01`.
3. Run `bash scripts/open-nix-deploy-fda.sh`. It opens System Settings > Privacy & Security >
   Full Disk Access and reveals `/Library/PrivilegedHelperTools/net.toqoz.nix-deploy.app` in Finder;
   add that app to the list.
   macOS allows only approved programs to update app bundles, so the job stops before switching without this access.
4. In the Tailscale policy, allow SSH from your own devices to forge01 as `deploy`, but not from forge01.
5. Check that each of these fails in a terminal on forge01. Coding agents run there as `agent` and can push to `main`,
   so if one succeeds, they can apply their own changes as root.

   ```sh
   ssh deploy@forge01 true
   sudo -k; sudo -n /bin/launchctl kickstart system/net.toqoz.nix-deploy
   ```

### Set up deploys to builder01

Do this once, on builder01's screen (Screen Sharing works). Follow [hosts/builder01/README.md](hosts/builder01/README.md)
first; its `accounts` step creates the `deploy` account.

1. Run `git pull --ff-only` and `nix run .#switch-builder01` from `steward` while `controller` is logged in.
2. Run `bash scripts/open-nix-deploy-fda.sh`. It opens System Settings > Privacy & Security >
   Full Disk Access and reveals `/Library/PrivilegedHelperTools/net.toqoz.nix-deploy.app` in Finder;
   add that app to the list.
   macOS allows only approved programs to update app bundles, so the job stops before switching without this access.
3. In the Tailscale policy, allow Tailscale SSH from your own devices to builder01 as `deploy`, but not from builder01. macOS Remote Login stays off.
4. Check through Tailscale SSH that each of these fails on builder01 as `steward`. If one succeeds, the deploy account or passwordless kickstart is reachable without the intended authentication.

   ```sh
   ssh deploy@builder01 true
   sudo -k; sudo -n /bin/launchctl kickstart system/net.toqoz.nix-deploy
   ```

## Update

Routine operations once a machine is set up. Day to day, work happens on
remilis: commit integrated changes, push, then run the host's deploy app.

| App | Run on | Applies | Use for |
| --- | ------ | ------- | ------- |
| `build-<host>` | Any Mac | Nothing; it only builds this checkout | Checking a change |
| `switch-<host>` | The target Mac | This checkout, with sudo | First activations and the changes listed below |
| `deploy-remilis` | remilis | GitHub's `main`, as root under launchd, started with sudo | Routine remilis updates |
| `deploy-forge01` | remilis | GitHub's `main`, as the `deploy` account and without a password | Routine forge01 updates |
| `deploy-builder01` | remilis | GitHub's `main`, as the `deploy` account and without a password | Routine builder01 updates, while `controller` is logged in |

For a routine update, push integrated changes, then run the host's deploy app from that host:

```sh
nix run .#deploy-remilis
```

For forge01 or builder01, run from remilis:

```sh
nix run .#deploy-forge01
nix run .#deploy-builder01
```

Each deploy lists the commits since the last deploy, fast-forwards the checkout, starts the launchd job `net.toqoz.nix-deploy`, and prints the job's log until the switch ends.
The job keeps running if the terminal or connection drops; its log is `/var/log/nix-deploy.log`.
If the checkout is not on a clean `main`, the deploy continues with a warning and the linked settings stay as they are.

`deploy-remilis` asks for Touch ID or the password through `sudo -k` on every run.
Coding agents run as `toqoz` too, so that prompt is the boundary that keeps them from applying `main` as root; do not add a passwordless rule for `toqoz`.

### When to switch instead of deploying

Use `switch-<host>` for:

- a change to the job's launchd settings or launcher in [darwin/deploy](darwin/deploy/default.nix)
- on remilis, a Karabiner-Elements or macSKK update. Their installers ask for a password, and a deploy has no terminal to ask in
- on remilis, trying uncommitted changes before pushing. A deploy applies GitHub's `main` and leaves the checkout's uncommitted changes alone

On remilis, `switch-remilis` needs the terminal app to have Full Disk Access, because activation runs inside that terminal.

Background: [docs/decisions/006-forge01-launchd-deploy.md](docs/decisions/006-forge01-launchd-deploy.md) and
[docs/decisions/007-remilis-launchd-deploy.md](docs/decisions/007-remilis-launchd-deploy.md).

## Run containers

`docker`, `docker compose`, and `docker buildx` work on remilis and forge01. [Colima](home/colima.nix) runs Docker Engine in a VM that starts at login.

- Containers can bind-mount only the home directory and `/nix/store`. Any other host path appears empty.
- A VM keeps the size it started with. After changing its CPUs or memory, or if it hangs, restart it. This stops the containers; those with a restart policy come back.

  ```sh
  colima stop
  launchctl kickstart -k gui/$(id -u)/org.nix-community.home.colima-default
  ```

- The log is `~/.local/state/colima/default.log`.
- `colima delete` removes the VM together with its settings file, so switch again before restarting it. Images and volumes stay unless you add `--data`.

## Clean up

On a Mac, free disk space in the Nix store:

```sh
nix run .#gc
```

This command uses sudo. It keeps the latest 3 system generations for
rollback, deletes older ones, collects garbage, and optimises the store.

## Sign in to agents on forge01

Run these from remilis and open each printed URL in the remilis browser.
Keep `-t`: the paste prompts need a terminal.

### Coding agents

| Agent | Command | After signing in |
| ----- | ------- | ---------------- |
| Claude Code | `ssh -t agent@forge01 claude`, then `/login` | Press `c` to copy the URL. Paste the code the browser shows at `Paste code here if prompted`. |
| Codex | `ssh -t -L 1455:localhost:1455 agent@forge01 codex login` | The browser returns to forge01 through the tunnel; nothing to paste. If port 1455 is busy on forge01, use `codex login --device-auth`. |
| pi | `ssh -t agent@forge01 ollama signin` | The default provider is Ollama cloud. For another provider, run `pi auth login <provider> --no-browser`. |

For a long-lived Claude Code token, run `ssh -t agent@forge01 claude setup-token`.

### MCP servers

Claude Code and Codex each keep their own MCP sign-in, so sign in to both Figma servers in both agents.
`Figma_0` and `Figma_1` are separate Figma accounts.

```sh
ssh -t agent@forge01 claude mcp login Figma_0
ssh -t agent@forge01 claude mcp login Figma_1
ssh -t agent@forge01 codex mcp login Figma_0 --no-browser
ssh -t agent@forge01 codex mcp login Figma_1 --no-browser
```

After signing in, the browser fails to load a `localhost` redirect.
Copy the full URL from the address bar and paste it at the prompt.

### Where credentials go

| Credentials | Storage over SSH |
| ----------- | ---------------- |
| Claude Code login and MCP sign-ins | The login Keychain when writable; otherwise `~/.claude/.credentials.json` (mode `0600`). The Keychain is usually locked over SSH. |
| Codex MCP sign-ins | Files under `~/.codex`; [home/agents/codex](home/agents/codex/default.nix) sets `mcp_oauth_credentials_store = "file"`. |

On forge01, prefer the file fallback: a locked Keychain after a reboot without a GUI login blocks reads.
To use the Keychain anyway, run `security unlock-keychain ~/Library/Keychains/login.keychain-db` in the same SSH session before signing in.
Moving an existing Claude Code login into the Keychain requires `/logout`, which also removes its MCP sign-ins.

## Package updates

### Update workflow

| Upstream type | Where to update | Action |
| ------------- | --------------- | ------ |
| Nix packages and modules | `flake.lock` | Run `nix flake update`, or `nix flake update <input>` for one upstream. |
| External skills | `flake.lock` | Update the skill inputs selected in [flake.nix](flake.nix). Switch deploys the selected revisions. |
| Locally packaged releases | Definitions below | Update versions or revisions and fetch hashes together. |
| asdf runtimes | [home/asdf/.tool-versions](home/asdf/.tool-versions) | Change the pins here, then run `asdf install` on each host. |
| Homebrew formulae and casks | Homebrew metadata | Switch and deploy upgrade Brew-managed packages. App-managed updates are listed below. |

`t/readme-inventory.test.mts` compares these tables with the configuration:
a new locally built package, Homebrew declaration, or flake input without a
row fails `node --test`, and so does a row whose target no longer exists.

### Upstream sources

The input names below work with `nix flake update <input>`.
Updating `flake.lock` does not update local package pins.

| Nix input | Upstream |
| --------- | -------- |
| `nixpkgs` | [NixOS/nixpkgs](https://github.com/NixOS/nixpkgs), `nixpkgs-unstable` |
| `home-manager` | [nix-community/home-manager](https://github.com/nix-community/home-manager) |
| `nix-darwin` | [nix-darwin/nix-darwin](https://github.com/nix-darwin/nix-darwin) |
| `sops-nix` | [Mic92/sops-nix](https://github.com/Mic92/sops-nix), secrets on both systems |
| `nixos-hardware` | [NixOS/nixos-hardware](https://github.com/NixOS/nixos-hardware), Intel CPU and SSD profiles for harbor01 |
| `disko` | [nix-community/disko](https://github.com/nix-community/disko), disk layout for harbor01 |
| `lanzaboote` | [nix-community/lanzaboote](https://github.com/nix-community/lanzaboote), Secure Boot for harbor01, release tag |
| `llm-agents` | [numtide/llm-agents.nix](https://github.com/numtide/llm-agents.nix) |
| `hunk` | [modem-dev/hunk](https://github.com/modem-dev/hunk), release tag with browser review assets |
| `agent-skills` | [Kyure-A/agent-skills-nix](https://github.com/Kyure-A/agent-skills-nix), skill deployment module |
| `android-nixpkgs` | [tadfisher/android-nixpkgs](https://github.com/tadfisher/android-nixpkgs), `stable` |

| Skill source | Upstream | Pin location |
| ------------ | -------- | ------------ |
| Local | [home/agents/skills](home/agents/skills) | This checkout |
| T3 pstack | [toqoz/t3-pstack](https://github.com/toqoz/t3-pstack) | `flake.lock`: `t3-pstack` |
| Anthropic | [anthropics/skills](https://github.com/anthropics/skills) | `flake.lock`: `anthropic-skills` |
| agent-browser | [vercel-labs/agent-browser](https://github.com/vercel-labs/agent-browser) | `flake.lock`: `vercel-agent-browser` |
| ketch | [1broseidon/ketch](https://github.com/1broseidon/ketch) | nixpkgs `ketch.src` (matches the installed CLI) |
| syno | [babarot/syno](https://github.com/babarot/syno) | [packages/syno.nix](packages/syno.nix) `src` (matches the installed CLI) |
| modern-web-guidance | [GoogleChrome/modern-web-guidance](https://github.com/GoogleChrome/modern-web-guidance), distributed through npm | [packages/modern-web-guidance.nix](packages/modern-web-guidance.nix) |

Skill selection and local adaptations live in
[home/agents/agent-skills](home/agents/agent-skills).

For changes in this repository, build each affected host, run `nix flake check`
and `node --test t/*.test.mts`, then commit. Apply committed changes from `main`
with `deploy-remilis`, `deploy-forge01`, and `deploy-builder01`.

Some updates require work outside this repository:

- Personal upstreams: update and publish `toqoz/t3-pstack`, then advance its lock here. Update the DeepSeek Harness application using the fork ops `sync.sh --install`; Nix manages its toolchain and service.
- Self-updating apps: update on each Mac through the app. A Nix lock update does not select their versions.
- ghalet runner VM on forge01: the Lima template and the ghalet deb inside the VM are updated by hand, as described in [darwin/ghalet/README.md](darwin/ghalet/README.md).
- macOS and Xcode Command Line Tools: update through Apple's system tools on each Mac.
- Project dependencies and project-specific runtimes: update their owning repositories and lockfiles.

### Local Nix packages

Update pins in the linked definitions, then build, check, and switch.
Unless noted below, these packages have no configured app self-update path.
A weekly launchd job on remilis runs `nix flake update` and
`scripts/update-packages.mts`, then opens a pull request through the gateway.
The package updater handles the npm packages and `clawpatrol` after a 48-hour
cooldown; other pins stay manual.

| Package | Definition |
| ------- | ---------- |
| android-cli | [Overlay](packages/android-cli-overlay.nix) |
| blender | [Package](packages/blender.nix) |
| clawpatrol | [Package](packages/clawpatrol.nix) |
| ghalet | [Package](packages/ghalet.nix) |
| Kanary | [Package](packages/kanary.nix) |
| modern-web-guidance | [Package](packages/modern-web-guidance.nix) |
| ntn | [Package](packages/ntn.nix) |
| syno | [Package](packages/syno.nix) |
| taildef | [Package](packages/taildef.nix) |
| vite-plus | [Package](packages/vite-plus.nix) |
| deepseek-harness, dedicated Node and pnpm | [Module](home/deepseek-harness/default.nix) |
| tailscale-serve | [Wrapper](packages/tailscale-serve.nix) |

- android-cli: the overlay carries a newer version and hash than the locked nixpkgs, because `android apksim` needs 1.1.17205650. That part turns itself off once nixpkgs catches up; the rename to `android-cli` must stay, since apksim refuses to start from a parent binary with another name.
- blender: pinned to the 4.5 LTS line, which the `blender` casks do not offer because they track the current release.
- clawpatrol: the gateway on harbor01 and its clients on remilis and forge01 share this pin. After an update, check whether `home/github-gateway/git.sh` is still needed.
- ghalet: runs on builder01. The runner VM on forge01 pins its own version in `darwin/ghalet/lima.yaml`; update both together.
- Kanary: automatic checks and installation are disabled in [app settings](darwin/apps/kanary.nix). Restart the app after switching.
- vite-plus: `VP_NO_UPDATE_CHECK=1` disables update checks and notices. The wrapper installs the pinned backend on first use and restores it if the active version changes. Manual `vp upgrade` can still change the version until the next wrapper invocation.

### Homebrew

[Switch](darwin/homebrew.nix) refreshes Brew metadata and upgrades packages.
Casks with `auto_updates true` use their app updater. Brew also upgrades them when the installed app is older than the cask, and quits a running app to do so.

| Update path | Packages |
| ----------- | -------- |
| Brew on switch | Formulas `lima` (forge01 only), `ollama`, `portless`; casks `capcut`, `macskk`, `raspberry-pi-imager` (forge01 only) |
| App self-update | `1password`, `aqua-voice`, `chatgpt`, `claude`, `figma`, `google-chrome`, `grok-bot`, `karabiner-elements`, `lark`, `linear`, `notion-calendar`, `paper-design`, `rex-app`, `zed` |

Cask policies checked on 2026-12-24. Definitions live in `darwin/apps/` and
`darwin/ghalet/`.

To force an update when an app updater falls behind:

```sh
brew upgrade --cask --greedy <name>
```
