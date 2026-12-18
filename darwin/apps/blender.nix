{ pkgs, ... }:
{
  my.apps.blender.appId = "org.blenderfoundation.blender";

  # Pinned to the 4.5 LTS line; the `blender` and `blender@lts` casks track
  # whatever Blender currently ships, so they cannot hold this version.
  environment.systemPackages = [ (pkgs.callPackage ../../packages/blender.nix { }) ];
}
