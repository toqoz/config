# gh and git through Claw Patrol on harbor01, which holds the GitHub tokens and
# applies the rules in hosts/harbor01/clawpatrol/gateway.hcl. Nothing here is
# specific to a machine. See docs/decisions/009.
#
# Importing this changes nothing until `clawpatrol join` has written its files;
# the scripts then switch over by themselves.
{ config, lib, pkgs, ... }:
let
  port = "3781";
  inherit (import ../lib/scripts.nix { inherit lib pkgs; }) script replaceCommand;

  gh = script "github-gateway-gh" ./gh.sh {
    inherit port;
    gh = lib.getExe pkgs.gh;
  };
  tunnel = script "github-gateway-tunnel" ./tunnel.sh {
    inherit port;
    cacert = "${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt";
    wireproxy = lib.getExe pkgs.wireproxy;
  };
in
{
  # Only `clawpatrol join` is used here. The Mac app's Network Extension would
  # take over every UDP flow of the machine, Tailscale's included.
  home.packages = [ (pkgs.callPackage ../../packages/clawpatrol.nix { }) ];

  # home/git-identities chooses the account; this only swaps its credentials.
  my.gitIdentities.gh = lib.getExe gh;

  programs.git = {
    package = replaceCommand pkgs.git ./git.sh { git = lib.getExe pkgs.git; };
    # Git skips a missing include, so this waits for the join as well. The path
    # names no home directory, which keeps the file the same on every host.
    includes = [{ path = "~/.local/state/github-gateway/gitconfig"; }];
  };

  launchd.agents.github-gateway = {
    enable = true;
    config = {
      ProgramArguments = [ (lib.getExe tunnel) ];
      EnvironmentVariables.HOME = config.home.homeDirectory;
      RunAtLoad = true;
      # Runs while joined, and starts when `clawpatrol join` writes the file.
      KeepAlive.PathState."${config.home.homeDirectory}/.config/clawpatrol/wg.conf" = true;
      ThrottleInterval = 10;
      ProcessType = "Background";
      StandardOutPath = "/dev/null";
      StandardErrorPath = "/dev/null";
    };
  };
}
