{ lib, osConfig, ... }:
{
  # Which Tailscale CLI talks to this host's client. The darwin side picks
  # the client (darwin/apps/tailscale.nix or darwin/tailscaled.nix); home
  # services follow that choice instead of hard-coding the GUI app path.
  options.my.tailscale.cli = lib.mkOption {
    type = lib.types.str;
    readOnly = true;
    default =
      if osConfig.services.tailscale.enable
      then lib.getExe osConfig.services.tailscale.package
      else "/Applications/Tailscale.app/Contents/MacOS/Tailscale";
    description = "Absolute path of the Tailscale CLI for this host's client.";
  };
}
