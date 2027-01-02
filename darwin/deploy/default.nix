# Switch this Mac to GitHub's `main` on demand, started by an on-demand launchd
# job.
#
# The job runs as root under launchd instead of inside the terminal session that
# starts it, so the switch keeps going when it restarts tailscaled and drops the
# connection, and macOS holds the job's launcher (not a terminal app) responsible
# for the file access that activation needs. Only `my.nixDeploy.user` may start
# the job, and it cannot choose what the job applies.
# Background: docs/decisions/006-forge01-launchd-deploy.md and
# docs/decisions/007-remilis-launchd-deploy.md.
{ config, lib, pkgs, ... }:
let
  job = import ./job.nix;
  cfg = config.my.nixDeploy;
  bundle = pkgs.runCommandCC "nix-deploy-launcher"
    {
      # The installed copy outlives this store path, so it must not load
      # anything garbage collection can delete.
      allowedReferences = [ ];
    }
    ''
      mkdir -p "$out/Contents/MacOS"
      # The linker puts the output file name in the code signature. Link under a
      # fixed name, or the signature refers to this store path.
      $CC -O2 -Wall -Wextra -Werror -o ${job.label} ${./launcher.c}
      mv ${job.label} "$out/Contents/MacOS/${job.label}"
      cat > "$out/Contents/Info.plist" <<'EOF'
      <?xml version="1.0" encoding="UTF-8"?>
      <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
      <plist version="1.0">
      <dict>
        <key>CFBundleIdentifier</key>
        <string>${job.label}</string>
        <key>CFBundleName</key>
        <string>${job.label}</string>
        <key>CFBundleExecutable</key>
        <string>${job.label}</string>
        <key>CFBundlePackageType</key>
        <string>APPL</string>
        <key>CFBundleVersion</key>
        <string>1</string>
        <key>CFBundleShortVersionString</key>
        <string>1.0</string>
        <key>LSBackgroundOnly</key>
        <true/>
      </dict>
      </plist>
      EOF
      /usr/bin/codesign --force --sign - --identifier ${job.label} "$out"
    '';
in
{
  options.my.nixDeploy = {
    host = lib.mkOption {
      type = lib.types.str;
      default = config.networking.localHostName;
      description = ''
        The flake attribute this Mac switches to, which is the host name used
        by `deploy-<host>`. Set it explicitly when `networking.localHostName`
        is not managed on the host.
      '';
    };

    user = lib.mkOption {
      type = lib.types.str;
      default = config.system.primaryUser;
      description = ''
        The only account allowed to start the deploy job.

        On forge01 this is a separate `deploy` account, because coding agents
        run as the primary user and can push to `main`. On remilis it is the
        primary user itself: sudo asks that user for Touch ID or a password, so
        agents running as the same account cannot start the job on their own.
      '';
    };

    passwordless = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Let `user` start the job without a password.

        Enable this only when `user` is not the account coding agents run as and
        nothing else can log in as it. If the account that runs agents can log
        in as `user`, or is `user`, a passwordless rule hands them root.
      '';
    };
  };

  config = {
    # macOS lets only approved programs modify signed app bundles, whatever the
    # user, and Home Manager, nix-darwin, and Brew all do so during activation.
    # Full Disk Access granted to this app bundle covers the whole job. macOS
    # 27.3 no longer accepts bare command-line binaries in the Full Disk Access
    # list. The grant is tied to the bundle's code hash, which changes with every
    # compiler update, so install it once and never replace it. To change it,
    # delete the installed copy, switch, and grant access again.
    system.activationScripts.preActivation.text = ''
      if [ ! -e ${job.app} ]; then
        echo "installing ${job.app}; grant it Full Disk Access (see README.md)" >&2
        mkdir -p ${dirOf job.app}
        rm -rf ${job.app}.new
        cp -R ${bundle} ${job.app}.new
        chown -R root:wheel ${job.app}.new
        chmod -R u=rwX,go=rX ${job.app}.new
        mv ${job.app}.new ${job.app}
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
      export NIX_DEPLOY_LAUNCHER=${job.app}
      exec /bin/bash ${../../scripts/nix-deploy-run.sh} \
        ${lib.getExe pkgs.git} ${job.repo} ${job.branch} ${cfg.host}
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

    # Only the launcher may be started this way: no `-k`, no other label, no
    # arguments. Written only where the user is a separate account; elsewhere
    # sudo's own authentication (Touch ID or password) is the boundary.
    security.sudo.extraConfig = lib.mkIf cfg.passwordless ''
      ${cfg.user} ALL=(root) NOPASSWD: /bin/launchctl kickstart system/${job.label}
    '';
  };
}
