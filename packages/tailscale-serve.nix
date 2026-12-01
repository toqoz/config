{ lib, writeShellScript, jq, tailscale }:
# `tailscale` is the host's CLI path; home modules pass config.my.tailscale.cli.
writeShellScript "tailscale-serve" (lib.replaceStrings
  [ "@tailscale@" "@jq@" ]
  [ tailscale (lib.getExe jq) ]
  (builtins.readFile ./tailscale-serve.bash))
