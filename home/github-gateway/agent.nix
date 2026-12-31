{ lib, pkgs, llm-agents, ... }:
let
  agents = llm-agents.packages.${pkgs.stdenv.hostPlatform.system};
  inherit (import ../lib/scripts.nix { inherit lib pkgs; }) script;
in
{
  home.packages = [
    (script "gateway-agent" ./agent.sh {
      claude = lib.getExe agents.claude-code;
      codex = lib.getExe agents.codex;
    })
  ];
}
