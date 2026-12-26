# Switch this Mac to GitHub's `main` on demand, started over SSH.
#
# `nix run .#deploy-<host>` starts a root launchd job here instead of running
# darwin-rebuild inside the SSH session, so the switch keeps going when it
# restarts tailscaled and drops the session. Only the `deploy` account may start
# the job, and it cannot choose what the job applies.
# Background: docs/decisions/006-forge01-launchd-deploy.md.
{ config, lib, pkgs, ... }:
let
  job = import ./job.nix;
  launcher = pkgs.runCommandCC "nix-deploy-launcher"
    {
      # The installed copy outlives this store path, so it must not load
      # anything garbage collection can delete.
      allowedReferences = [ ];
    }
    ''
      # The linker puts the output file name in the code signature. Link under a
      # fixed name, or the signature refers to this store path.
      $CC -O2 -Wall -Wextra -Werror -o ${job.label} ${./launcher.c}
      mv ${job.label} "$out"
    '';
in
{
  # macOS lets only approved programs modify signed app bundles, whatever the
  # user, and Home Manager, nix-darwin, and Brew all do so during activation.
  # Full Disk Access granted to this launcher covers the whole job. The grant is
  # tied to the file's code hash, which changes with every compiler update, so
  # install it once and never replace it. To change it, delete the installed
  # copy, switch, and grant access again.
  system.activationScripts.preActivation.text = ''
    if [ ! -e ${job.launcher} ]; then
      echo "installing ${job.launcher}; grant it Full Disk Access (see README.md)" >&2
      mkdir -p ${dirOf job.launcher}
      install -m 0755 -o root -g wheel ${launcher} ${job.launcher}.new
      mv ${job.launcher}.new ${job.launcher}
    fi
  '';

  # nix-darwin unloads a daemon whose plist changed, which would stop a deploy
  # half way through its own activation. The plist therefore names only fixed
  # paths; store paths live in this script, which the launcher runs.
  environment.etc."nix-deploy/run".text = ''
    #!/bin/bash
    export HOME=/var/root
    export NIX_SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt
    export NIX_DEPLOY_LOG=${job.log}
    export NIX_DEPLOY_REVISION=${job.revision}
    export NIX_DEPLOY_LAUNCHER=${job.launcher}
    exec /bin/bash ${../../scripts/nix-deploy-run.sh} \
      ${lib.getExe pkgs.git} ${job.repo} ${job.branch} ${config.networking.localHostName}
  '';

  # No RunAtLoad, KeepAlive, or schedule: it runs only when kickstarted.
  launchd.daemons.nix-deploy.serviceConfig = {
    Label = job.label;
    ProgramArguments = [ job.launcher ];
    StandardOutPath = job.log;
    StandardErrorPath = job.log;
    # If the plist does change, let the activation finish after launchd stops
    # the job instead of leaving the system half switched.
    AbandonProcessGroup = true;
  };

  # Not the primary user: coding agents run as that account and can push to
  # `main`, so being able to start the job as well would give them root. The rule
  # covers the exact command only: no `-k`, no other label, no arguments.
  security.sudo.extraConfig = ''
    ${job.user} ALL=(root) NOPASSWD: /bin/launchctl kickstart system/${job.label}
  '';
}
