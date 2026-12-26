# Switch this Mac to GitHub's `main` on demand, started over SSH.
#
# `nix run .#deploy-<host>` starts a root launchd job here instead of running
# darwin-rebuild inside the SSH session. The account can start the job without
# a password but cannot choose what it applies, and the switch keeps going when
# the switch itself restarts tailscaled and drops the session.
# Background: docs/decisions/006-forge01-launchd-deploy.md.
{ config, lib, pkgs, ... }:
let
  job = import ./job.nix;
  user = config.system.primaryUser;
in
{
  # nix-darwin unloads a daemon whose plist changed, which would stop a deploy
  # half way through its own activation. The plist therefore names only fixed
  # paths; store paths live in this launcher.
  environment.etc."nix-deploy/run".text = ''
    #!/bin/bash
    export HOME=/var/root
    export NIX_SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt
    export NIX_DEPLOY_LOG=${job.log}
    exec /bin/bash ${../../scripts/nix-deploy-run.sh} \
      ${lib.getExe pkgs.git} toqoz/config main ${config.networking.localHostName}
  '';

  # No RunAtLoad, KeepAlive, or schedule: it runs only when kickstarted.
  launchd.daemons.nix-deploy.serviceConfig = {
    Label = job.label;
    ProgramArguments = [ "/bin/bash" "/etc/nix-deploy/run" ];
    StandardOutPath = job.log;
    StandardErrorPath = job.log;
    # If the plist does change, let the activation finish after launchd stops
    # the job instead of leaving the system half switched.
    AbandonProcessGroup = true;
  };

  # The exact command only: no `-k`, no other label, no arguments.
  security.sudo.extraConfig = ''
    ${user} ALL=(root) NOPASSWD: /bin/launchctl kickstart system/${job.label}
  '';

  # macOS lets only approved GUI programs modify signed app bundles, whatever
  # the user, so an activation started over SSH or by launchd must not touch
  # them: Home Manager would abort on its copies in ~/Applications, and Brew
  # would fail to replace a cask.
  home-manager.users.${user}.targets.darwin.copyApps.enable = false;
  homebrew.onActivation.upgrade = lib.mkForce false;
}
