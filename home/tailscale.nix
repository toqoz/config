{ lib, osConfig, ... }:
{
  # The Tailscale CLI that talks to this host's client. Every darwin host
  # runs tailscaled (darwin/tailscaled.nix); home services take the CLI from
  # here instead of hard-coding a path.
  options.my.tailscale.cli = lib.mkOption {
    type = lib.types.str;
    readOnly = true;
    default = lib.getExe osConfig.services.tailscale.package;
    description = "Absolute path of the Tailscale CLI for this host's client.";
  };
}
