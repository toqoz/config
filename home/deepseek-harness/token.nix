# `dsh-token`: move the DSH sign-in token from forge01's log into 1Password.
#
# For the Mac where 1Password is unlocked, not for forge01: coding agents run
# there, so that host only hands over its log and never talks to 1Password.
{ lib, pkgs, ... }:
let
  inherit (import ../lib/scripts.nix { inherit lib pkgs; }) script;
in
{
  home.packages = [
    (script "dsh-token" ./token.sh {
      host = "agent@forge01";
      # StandardOutPath of the service; checks/forge01.nix keeps the two equal.
      log = "/Users/agent/.local/share/deepseek-harness/log/stdout.log";
      title = "DSH forge01";
      jq = lib.getExe pkgs.jq;
    })
  ];
}
