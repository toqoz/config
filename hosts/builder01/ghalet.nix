# GitHub Actions runners directly on this Mac for a private repository's CI.
# The Linux runner on forge01 is a VM and lives in darwin/ghalet.
#
# ghalet runs as `controller` and starts each job as `runner`. Both are standard
# accounts, so jobs have no sudo, do not control tailscaled, and cannot read
# ghalet's GitHub App key. Jobs do share `runner` with each other: allow only
# trusted private repositories. Setup and operations: ./README.md
{ config, lib, pkgs, ... }:
let
  controller = "controller";
  jobs = "runner"; # Also in config.yaml.
  home = "/Users/${controller}";
  ghalet = pkgs.callPackage ../../packages/ghalet.nix { };
  helper = "${lib.getExe ghalet} __ghalet_runner_user";
in
{
  assertions = [
    {
      assertion = !(lib.elem config.system.primaryUser [ controller jobs ]);
      message = "builder01: ${controller} and ${jobs} must be standard accounts, not system.primaryUser.";
    }
  ];

  environment.systemPackages = [ ghalet pkgs.rustup ];

  # Give the runner account a default toolchain so plain cargo/rustc work.
  # Repositories can still select their own via rust-toolchain.toml, which
  # rustup installs into the runner home on demand.
  system.activationScripts.postActivation.text = lib.mkAfter ''
    as_runner() {
      /usr/bin/sudo -u ${jobs} /usr/bin/env HOME=/Users/${jobs} \
        PATH=/usr/bin:/bin:/usr/sbin:/sbin \
        CARGO_HOME=/Users/${jobs}/.cargo RUSTUP_HOME=/Users/${jobs}/.rustup "$@"
    }
    if ! as_runner ${pkgs.rustup}/bin/rustc --version >/dev/null 2>&1; then
      echo "setting up the default Rust toolchain for ${jobs}" >&2
      # Drop a half-installed stable toolchain, which rustup otherwise keeps.
      as_runner ${pkgs.rustup}/bin/rustup toolchain uninstall stable >/dev/null 2>&1 || true
      if ! as_runner ${pkgs.rustup}/bin/rustup default stable ||
         ! as_runner ${pkgs.rustup}/bin/rustc --version >/dev/null 2>&1; then
        echo "Warning: Rust stable was not installed for ${jobs}; check the network and reapply." >&2
      fi
    fi
  '';

  # Upstream's packaging/sudoers with the names used here. ghalet also needs to
  # be in the primary group of the job account; both have macOS's default, staff.
  security.sudo.extraConfig = ''
    Defaults:${controller} !use_pty
    ${controller} ALL=(${jobs}:staff) NOPASSWD: ${helper}, ${helper} *
  '';

  # Both accounts are created by hand, because nix-darwin would create them
  # without a password. This one also has to unlock FileVault.
  users.users.${controller}.home = home;

  home-manager.users.${controller} = { lib, ... }: {
    home.username = controller;
    home.homeDirectory = home;
    home.stateVersion = "26.05";

    home.activation.prepareGhalet = lib.hm.dag.entryBetween [ "setupLaunchAgents" ] [ "writeBoundary" ] ''
      run mkdir -p ${home}/Library/Logs
      if [ ! -e ${home}/.config/ghalet/config.yaml ]; then
        run install -d -m 0700 ${home}/.config/ghalet
        run install -m 0600 ${./config.yaml} ${home}/.config/ghalet/config.yaml
      fi
    '';

    # In the login session: programs that need the window server fail in jobs
    # started from a LaunchDaemon.
    launchd.agents.ghalet = {
      enable = true;
      domain = "gui";
      config = {
        ProgramArguments = [ (lib.getExe ghalet) "run" ];
        RunAtLoad = true;
        KeepAlive.SuccessfulExit = false;
        ThrottleInterval = 30;
        # Other types get less CPU and disk bandwidth.
        ProcessType = "Interactive";
        # ghalet gives running jobs 10 minutes to finish.
        ExitTimeOut = 900;
        AbandonProcessGroup = false;
        StandardOutPath = "${home}/Library/Logs/ghalet.jsonl";
        StandardErrorPath = "${home}/Library/Logs/ghalet.stderr.log";
      };
    };
  };

  power = {
    sleep.computer = "never";
    sleep.harddisk = "never";
    restartAfterPowerFailure = true;
    restartAfterFreeze = true;
  };

  # An update restarts the Mac, and FileVault then keeps it at the unlock screen
  # until someone logs in.
  system.defaults.SoftwareUpdate.AutomaticallyInstallMacOSUpdates = false;
}
