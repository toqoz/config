final: prev:
let
  # `apksim` first ships in 1.1.17205650, which nixpkgs-unstable does not have
  # yet. Version and hash follow nixpkgs master. This part turns itself off once
  # the locked nixpkgs catches up.
  version = "1.1.17205650";
  updated =
    if prev.lib.versionAtLeast prev.android-cli.version version then
      prev.android-cli
    else
      prev.android-cli.overrideAttrs {
        inherit version;
        src = final.fetchurl {
          url = "https://dl.google.com/android/cli/${version}/darwin_arm64/android-cli";
          hash = "sha256-fg3ShLTw5h1xXYfjOQX3ermgSislZ88S8PVqmeSKqfY=";
        };
      };
in
{
  # apksim exits with "To use apksim, call android apksim" unless the executable
  # of its parent process is named `android-cli`, so install it under that name
  # and keep `android` as a symlink.
  android-cli = updated.overrideAttrs (old: {
    postInstall = (old.postInstall or "") + ''
      mv $out/bin/android $out/bin/android-cli
      ln -s android-cli $out/bin/android
    '';
  });
}
