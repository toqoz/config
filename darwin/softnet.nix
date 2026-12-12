{ config, pkgs, ... }:
let
  softnet = "${pkgs.softnet}/bin/softnet";
in
{
  # Softnet: isolated networking for Tart VMs (`tart run --net-softnet`).
  # Tart itself is installed by home/tart.nix; softnet is useless without it.
  # Licensed under FSL-1.1-ALv2, which nixpkgs marks unfree.
  my.unfreePackages = [ "softnet" ];

  environment.systemPackages = [ pkgs.softnet ];

  # Softnet needs root to set up vmnet, then drops privileges. The Nix store
  # cannot hold SUID binaries, so grant passwordless sudo instead. Tart probes
  # `sudo -n softnet --help` through PATH (the system profile symlink), while
  # softnet re-executes its resolved store path via `sudo -n`; allow both.
  # Both paths are root-owned, so the grant cannot be redirected by the user.
  security.sudo.extraConfig = ''
    ${config.system.primaryUser} ALL=(root) NOPASSWD: ${softnet}, /run/current-system/sw/bin/softnet
  '';
}
