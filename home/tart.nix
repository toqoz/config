{ pkgs, ... }:
{
  # Tart: macOS/Linux VMs on Apple Silicon via Virtualization.framework.
  # Licensed under FSL-1.1-ALv2, which nixpkgs marks unfree.
  my.unfreePackages = [ "tart" ];

  home.packages = [ pkgs.tart ];
}
