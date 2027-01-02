{
  description = "Home Manager configuration of toqoz";

  inputs = {
    nixos-hardware = {
      url = "github:NixOS/nixos-hardware";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    lanzaboote = {
      url = "github:nix-community/lanzaboote/v1.2.0";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nixpkgs.url = "github:nixos/nixpkgs/nixpkgs-unstable";
    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nix-darwin = {
      url = "github:nix-darwin/nix-darwin";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    llm-agents = {
      url = "github:numtide/llm-agents.nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    hunk = {
      url = "github:modem-dev/hunk/v0.26.0";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    agent-skills = {
      url = "github:Kyure-A/agent-skills-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    anthropic-skills = {
      url = "github:anthropics/skills";
      flake = false;
    };
    t3-pstack = {
      url = "github:toqoz/t3-pstack";
      flake = false;
    };
    vercel-agent-browser = {
      url = "github:vercel-labs/agent-browser";
      flake = false;
    };
    android-nixpkgs = {
      url = "github:tadfisher/android-nixpkgs/stable";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      home-manager,
      nix-darwin,
      sops-nix,
      nixos-hardware,
      disko,
      lanzaboote,
      llm-agents,
      hunk,
      agent-skills,
      anthropic-skills,
      t3-pstack,
      vercel-agent-browser,
      android-nixpkgs,
      ...
    }:
    let
      system = "aarch64-darwin";
      pkgs = import nixpkgs { inherit system; };

      # Shared shell snippet: catch untracked .nix files before Nix evaluates
      # the flake, because flakes ignore files that git does not track.
      checkUntrackedNix = ''
        if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
          untracked="$(git ls-files --others --exclude-standard -- '*.nix')"
          if [ -n "$untracked" ]; then
            echo "ERROR: Untracked .nix files detected (Nix flakes ignore untracked files):" >&2
            echo "$untracked" >&2
            echo "Run 'git add <file>' and try again." >&2
            exit 1
          fi
        fi
      '';

      mkDarwinCommand =
        {
          command,
          host,
          useSudo ? false,
        }:
        pkgs.writeShellApplication {
          name = "darwin-${command}-${host}";
          runtimeInputs = [
            pkgs.git
            nix-darwin.packages.${system}.default
          ];
          text = ''
            set -euo pipefail

            repo_root="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
            ${checkUntrackedNix}
            ${if useSudo then "exec sudo \"$(command -v darwin-rebuild)\" ${command} --flake \"$repo_root#${host}\" \"$@\"" else "exec darwin-rebuild ${command} --flake \"$repo_root#${host}\" \"$@\""}
          '';
        };

      mkDarwinDiffCommand = host: pkgs.writeShellApplication {
        name = "darwin-diff-${host}";
        runtimeInputs = [ pkgs.git pkgs.nix pkgs.nvd pkgs.coreutils ];
        text = ''
          set -euo pipefail

          repo_root="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
          ${checkUntrackedNix}
          tmpdir="$(mktemp -d)"
          trap 'rm -rf "$tmpdir"' EXIT
          nix build "$repo_root#darwinConfigurations.${host}.system" -o "$tmpdir/result"
          if [ -e /run/current-system ]; then
            nvd diff /run/current-system "$tmpdir/result"
          else
            readlink -f "$tmpdir/result"
          fi
        '';
      };

      verifyCommand = pkgs.writeShellApplication {
        name = "verify";
        runtimeInputs = [ pkgs.git pkgs.nix ];
        text = ''
          set -euo pipefail

          repo_root="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
          cd "$repo_root"
          ${checkUntrackedNix}
          nix flake check --no-build
        '';
      };

      # Start the on-demand switch job of a host that imports darwin/deploy, from
      # another Mac. Unlike `switch-<host>`, it applies GitHub's main.
      mkDeployCommand = host:
        let
          job = import ./darwin/deploy/job.nix;
          inherit (self.darwinConfigurations.${host}.config.my.nixDeploy) user;
          inherit (import (./hosts + "/${host}")) username;
        in
        pkgs.writeShellApplication {
          name = "deploy-${host}";
          runtimeInputs = [ pkgs.bash pkgs.git ];
          text = ''
            export DEPLOY_LABEL=${job.label} DEPLOY_LOG=${job.log} DEPLOY_REVISION=${job.revision}
            export DEPLOY_REPO=${job.repo} DEPLOY_BRANCH=${job.branch}
            export DEPLOY_CHECKOUT=src/github.com/toqoz/config
            exec bash ${./scripts/deploy-darwin.sh} ${user}@${host} ${username}@${host}
          '';
        };

      # Start the on-demand switch job of this Mac, which runs it under launchd
      # as root. The kickstart itself needs sudo, so it asks the account for
      # Touch ID or its password.
      mkTailnetApp = command:
        let
          taildef = pkgs.callPackage ./packages/taildef.nix { };
        in
        pkgs.writeShellApplication {
          name = "tailnet-${command}";
          runtimeInputs = [ pkgs.git pkgs.sops pkgs.python3 taildef ];
          text = ''
            exec bash ${./scripts/tailnet.sh} ${command} "$@"
          '';
        };

      mkLocalDeployCommand = host:
        let
          job = import ./darwin/deploy/job.nix;
        in
        pkgs.writeShellApplication {
          name = "deploy-${host}";
          runtimeInputs = [ pkgs.bash pkgs.git pkgs.coreutils ];
          text = ''
            if [ "$(hostname -s)" != "${host}" ]; then
              echo "deploy-${host} starts the job on ${host}; run it there" >&2
              exit 1
            fi
            repo_root="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
            export DEPLOY_LABEL=${job.label} DEPLOY_LOG=${job.log} DEPLOY_REVISION=${job.revision}
            export DEPLOY_REPO=${job.repo} DEPLOY_BRANCH=${job.branch}
            exec bash ${./scripts/deploy-local.sh} "$repo_root"
          '';
        };

      buildRas01 = commandPkgs: commandPkgs.writeShellApplication {
        name = "build-ras01";
        runtimeInputs = [ commandPkgs.git ];
        text = ''
          repo_root="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
          ${checkUntrackedNix}
          exec nix build "$repo_root#nixosConfigurations.ras01.config.system.build.toplevel" "$@"
        '';
      };

      switchRas01 =
        let linuxPkgs = nixpkgs.legacyPackages.aarch64-linux;
        in linuxPkgs.writeShellApplication {
          name = "switch-ras01";
          runtimeInputs = [ linuxPkgs.git linuxPkgs.nixos-rebuild ];
          text = ''
            repo_root="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
            ${checkUntrackedNix}
            exec sudo "$(command -v nixos-rebuild)" switch --flake "$repo_root#ras01" "$@"
          '';
        };

      gcCommand = pkgs.writeShellApplication {
        name = "nix-gc";
        text = ''
          set -euo pipefail
          echo "Deleting system generations except the latest 3..."
          sudo nix-env --delete-generations +3 -p /nix/var/nix/profiles/system
          echo "Collecting garbage..."
          sudo nix-collect-garbage
          echo "Optimising nix store..."
          nix store optimise
        '';
      };
      mkDarwinHost = hostName: { username, darwinModule, homeModule }: nix-darwin.lib.darwinSystem {
        modules = [
          darwinModule
          sops-nix.darwinModules.sops
          home-manager.darwinModules.home-manager
          {
            users.users.${username}.home = "/Users/${username}";
            system.primaryUser = username;
            # android-nixpkgs' hmModule references `pkgs.androidSdk`, which is
            # supplied by its overlay. Because `home-manager.useGlobalPkgs` is
            # true, the overlay must live at the nix-darwin `nixpkgs` level.
            nixpkgs.overlays = [
              android-nixpkgs.overlays.default
              (import ./packages/android-cli-overlay.nix)
              # Local workaround for nixpkgs-unstable / darwin breakage
              # encountered after a `nix flake update`:
              #
              # The `pptx` skill pulls `python3Packages.markitdown`,
              # whose audio subgraph (pydub, speechrecognition,
              # openai-whisper, faster-whisper, av) trips a chain of
              # sandbox-killed test/import phases and a transitive
              # libcdio-paranoia compile error on darwin. The pptx
              # skill only ever uses markitdown for PPTX → markdown
              # conversion, so we strip the audio deps from
              # markitdown directly — that cuts the failing subtree
              # off at the root and avoids per-leaf overrides.
              # `ffmpeg-full → ffmpeg-headless` is kept as a belt
              # in case any other consumer in the closure pulls
              # ffmpeg-full (kvazaar / chromaprint / libcdio-paranoia
              # are not built into the headless variant).
              #
              # `python3Packages` is re-aliased explicitly because the
              # top-level alias in nixpkgs is frozen at the original
              # `python3.pkgs` and does NOT track this overlay —
              # consumers that reference `python3Packages.<pkg>` would
              # otherwise silently fall back to the unpatched python.
              (final: prev: {
                ffmpeg-full = prev.ffmpeg-headless;
                python3 = prev.python3.override {
                  packageOverrides = _: pyprev: {
                    markitdown = pyprev.markitdown.overridePythonAttrs (old:
                      let
                        excluded = [ "pydub" "speechrecognition" "openai-whisper" "faster-whisper" "av" ];
                        keep = p: !(builtins.elem (p.pname or p.name or "") excluded);
                      in
                      {
                        propagatedBuildInputs = builtins.filter keep (old.propagatedBuildInputs or [ ]);
                        dependencies = builtins.filter keep (old.dependencies or [ ]);
                        doCheck = false;
                      });
                  };
                };
                python3Packages = final.python3.pkgs;
              })
            ];
            home-manager.useGlobalPkgs = true;
            home-manager.useUserPackages = true;
            home-manager.sharedModules = [
              agent-skills.homeManagerModules.default
              android-nixpkgs.hmModule
            ];
            home-manager.extraSpecialArgs = {
              inherit hostName;
              inherit llm-agents;
              inherit hunk;
              inherit anthropic-skills;
              inherit t3-pstack;
              inherit vercel-agent-browser;
            };
            home-manager.users.${username} = {
              imports = [ homeModule ];
              home.username = username;
              home.homeDirectory = "/Users/${username}";
            };
          }
        ];
      };

      # Linux hosts use Home Manager the same way darwin hosts do, so their
      # user-level tooling lives in `home/` instead of NixOS options.
      mkNixosHost =
        { username, nixosModule, homeModule }:
        nixpkgs.lib.nixosSystem {
          specialArgs = { inherit nixos-hardware disko lanzaboote; };
          modules = [
            nixosModule
            sops-nix.nixosModules.sops
            home-manager.nixosModules.home-manager
            {
              home-manager.useGlobalPkgs = true;
              home-manager.useUserPackages = true;
              home-manager.users.${username} = {
                imports = [ homeModule ];
                home.username = username;
                home.homeDirectory = "/home/${username}";
              };
            }
          ];
        };
    in
    {
      packages.${system} = builtins.listToAttrs (nixpkgs.lib.concatMap
        (host: map
          (command: {
            name = "${command}-${host}";
            value = mkDarwinCommand {
              inherit command host;
              useSudo = command == "switch";
            };
          })
          [ "build" "switch" ])
        (builtins.attrNames self.darwinConfigurations));

      apps.${system} = builtins.mapAttrs
        (name: package: {
          type = "app";
          program = "${package}/bin/darwin-${name}";
        })
        self.packages.${system} // {
        build-ras01 = {
          type = "app";
          program = "${buildRas01 pkgs}/bin/build-ras01";
        };
        deploy-forge01 = {
          type = "app";
          program = "${mkDeployCommand "forge01"}/bin/deploy-forge01";
        };
        deploy-builder01 = {
          type = "app";
          program = "${mkDeployCommand "builder01"}/bin/deploy-builder01";
        };
        deploy-remilis = {
          type = "app";
          program = "${mkLocalDeployCommand "remilis"}/bin/deploy-remilis";
        };
        gc = {
          type = "app";
          program = "${gcCommand}/bin/nix-gc";
        };
        tailnet-validate = {
          type = "app";
          program = "${mkTailnetApp "validate"}/bin/tailnet-validate";
        };
        tailnet-plan = {
          type = "app";
          program = "${mkTailnetApp "plan"}/bin/tailnet-plan";
        };
        tailnet-apply = {
          type = "app";
          program = "${mkTailnetApp "apply"}/bin/tailnet-apply";
        };
        verify = {
          type = "app";
          program = "${verifyCommand}/bin/verify";
        };
      } // builtins.listToAttrs (map
        (host: {
          name = "diff-${host}";
          value = {
            type = "app";
            program = "${mkDarwinDiffCommand host}/bin/darwin-diff-${host}";
          };
        })
        (builtins.attrNames self.darwinConfigurations));

      apps.aarch64-linux.build-ras01 = {
        type = "app";
        program = "${buildRas01 nixpkgs.legacyPackages.aarch64-linux}/bin/build-ras01";
      };

      apps.aarch64-linux.switch-ras01 = {
        type = "app";
        program = "${switchRas01}/bin/switch-ras01";
      };

      # Auto-discover per-module tests at `home/<mod>/tests.nix`. Each such
      # file is a function `{ pkgs }: { <test-name> = drv; ... }` whose keys
      # are then prefixed with `<mod>-` to land at
      # `checks.<system>.<mod>-<test-name>`. Adding tests for a new module
      # is a matter of dropping a `tests.nix` next to it; no edit here.
      checks.${system} =
        let
          inherit (nixpkgs) lib;
          modules = builtins.readDir ./home;
          candidates = lib.mapAttrsToList
            (name: _: { mod = name; path = ./home + "/${name}/tests.nix"; })
            modules;
          present = builtins.filter ({ path, ... }: builtins.pathExists path) candidates;
        in
        builtins.listToAttrs (lib.concatMap
          ({ mod, path }:
            lib.mapAttrsToList
              (testName: drv: { name = "${mod}-${testName}"; value = drv; })
              (import path { inherit pkgs; })
          )
          present) // {
            forge01 = import ./checks/forge01.nix {
              inherit pkgs lib llm-agents;
              forge = self.darwinConfigurations.forge01.config;
              remilis = self.darwinConfigurations.remilis.config;
            };
            builder01 = import ./checks/builder01.nix {
              inherit pkgs lib;
              runner = self.darwinConfigurations.builder01.config;
            };
            ras01-object-storage = import ./checks/ras01-object-storage.nix {
              inherit pkgs lib;
              ras01 = self.nixosConfigurations.ras01.config;
            };
            ras01-tailscale-serve = import ./checks/ras01-tailscale-serve.nix {
              inherit pkgs lib;
              ras01 = self.nixosConfigurations.ras01.config;
            };
            harbor01-clawpatrol = import ./checks/harbor01-clawpatrol.nix {
              inherit pkgs lib;
              harbor01 = self.nixosConfigurations.harbor01.config;
              machines = {
                remilis = self.darwinConfigurations.remilis.config.home-manager.users.toqoz;
                forge01 = self.darwinConfigurations.forge01.config.home-manager.users.agent;
              };
            };
            harbor01-otel-lgtm = import ./checks/harbor01-otel-lgtm.nix {
              inherit pkgs lib;
              harbor01 = self.nixosConfigurations.harbor01.config;
            };
            ras01-git-identities = import ./checks/ras01-git-identities.nix {
              inherit pkgs lib;
              ras01 = self.nixosConfigurations.ras01.config;
            };
          };

      darwinConfigurations = nixpkgs.lib.mapAttrs mkDarwinHost {
        remilis = import ./hosts/remilis;
        forge01 = import ./hosts/forge01;
        builder01 = import ./hosts/builder01;
      };

      # Linux hosts are built on the host itself (or on another aarch64-linux
      # machine); forge01 cannot build aarch64-linux derivations, because Nix is
      # owned by nix-installer there and no Linux builder is configured.
      nixosConfigurations = nixpkgs.lib.mapAttrs (_: mkNixosHost) {
        ras01 = import ./hosts/ras01;
        harbor01 = import ./hosts/harbor01;
      };
    };
}
