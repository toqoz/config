# GitHub Actions runners directly on this Mac, for jobs that need Xcode. The
# Linux runner on forge01 is a VM and lives in darwin/ghalet.
#
# Jobs run as `runner`, a standard account that is not the primary user, so they
# have no sudo and do not control tailscaled. They do share that account with
# ghalet, its GitHub App key, and each other: allow only trusted private
# repositories. Setup and operations: ./README.md
{ config, lib, pkgs, ... }:
let
  # actions/setup-python needs /Users/runner; see config.yaml.
  user = "runner";
  home = "/Users/${user}";
  ghalet = pkgs.callPackage ../../packages/ghalet.nix { };
in
{
  assertions = [
    {
      assertion = config.system.primaryUser != user;
      message = "darwin/ghalet-macos: jobs run as ${user}, so it must not be system.primaryUser.";
    }
  ];

  environment.systemPackages = [ ghalet ];

  # The account is created by hand, because nix-darwin would create it without
  # a password and automatic login needs one.
  users.users.${user}.home = home;

  home-manager.users.${user} = { lib, ... }: {
    home.username = user;
    home.homeDirectory = home;
    home.stateVersion = "26.05";

    home.activation.prepareGhalet = lib.hm.dag.entryBetween [ "setupLaunchAgents" ] [ "writeBoundary" ] ''
      run mkdir -p ${home}/hostedtoolcache ${home}/Library/Logs
      if [ ! -e ${home}/.config/ghalet/config.yaml ]; then
        run install -d -m 0700 ${home}/.config/ghalet
        run install -m 0600 ${./config.yaml} ${home}/.config/ghalet/config.yaml
      fi
    '';

    # In the login session, because the iOS Simulator and code signing need one.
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

  # An update restarts the Mac in the middle of a job.
  system.defaults.SoftwareUpdate.AutomaticallyInstallMacOSUpdates = false;
}
