# `dsh-token`: move the DSH sign-in token from forge01's log into 1Password.
#
# Both Macs have it. forge01 edits its own log; remilis does so over SSH.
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
      vault = "Shared with Agents of Forge";
      title = "DSH forge01";
      op = "${../zsh/functions/op}";
      jq = lib.getExe pkgs.jq;
    })
  ];
}
