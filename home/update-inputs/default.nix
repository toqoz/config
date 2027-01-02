# Weekly job on remilis that updates flake.lock and local package pins in a
# temporary worktree, then opens a pull request through the GitHub gateway.
{ config, lib, pkgs, ... }:
let
  cfg = config.my.updateInputs;
  stateDir = "${config.xdg.stateHome}/update-inputs";
  script = pkgs.writeShellApplication {
    name = "update-inputs";
    text = lib.replaceStrings
      [ "@repoRoot@" "@node@" ]
      [ config.my.repoPath (lib.getExe pkgs.nodejs) ]
      (builtins.readFile ./update-inputs.sh);
  };
in
{
  options.my.updateInputs = {
    enable = lib.mkEnableOption "weekly flake.lock and local package updates";
  };

  config = lib.mkIf cfg.enable {
    home.activation.prepareUpdateInputsState = lib.hm.dag.entryBefore [ "setupLaunchAgents" ] ''
      umask 077
      mkdir -p ${lib.escapeShellArg stateDir}
      chmod 700 ${lib.escapeShellArg stateDir}
    '';

    launchd.agents.update-inputs = {
      enable = true;
      domain = "gui";
      config = {
        ProgramArguments = [ (lib.getExe script) ];
        EnvironmentVariables = {
          HOME = config.home.homeDirectory;
          PATH = lib.concatStringsSep ":" [
            "${config.home.profileDirectory}/bin"
            "/nix/var/nix/profiles/default/bin"
            "/usr/bin"
            "/bin"
            "/usr/sbin"
            "/sbin"
          ];
        };
        StartCalendarInterval = [
          {
            Weekday = 0;
            Hour = 9;
            Minute = 23;
          }
        ];
        RunAtLoad = false;
        ProcessType = "Background";
        Umask = 63;
        StandardOutPath = "${stateDir}/stdout.log";
        StandardErrorPath = "${stateDir}/stderr.log";
      };
    };
  };
}
