{
  stdenv,
  lib,
  fetchurl,
}:

let
  version = "0.23.38";

  # Pre-built release artifacts published at https://ntn.dev/releases/.
  # No source repository is published (Beta), so we consume the
  # vendor-signed binaries directly. Refresh `version` and each `sha256`
  # together when bumping — the checksums are served alongside the
  # tarballs as `<archive>.tar.gz.sha256`.
  sources = {
    aarch64-darwin = {
      target = "aarch64-apple-darwin";
      sha256 = "bb5f2898a25c6b89073c0e2408a60cd236026f150f15d64f4a229f51edf35f52";
    };
    x86_64-darwin = {
      target = "x86_64-apple-darwin";
      sha256 = "2692422854def1ae91a9c3274a8d1682a84884e56d591fff4e1625958f901687";
    };
    aarch64-linux = {
      target = "aarch64-unknown-linux-musl";
      sha256 = "04831ec267c1113a8653ee2e265d63b6d31ae660b670d7d2d3efadfd74a58a02";
    };
    x86_64-linux = {
      target = "x86_64-unknown-linux-musl";
      sha256 = "71e82f9aa21a477ac9b9f1a8b45f6a13ad82ae7cd87b9b55cc3f0955c4477c4a";
    };
  };

  selected =
    sources.${stdenv.hostPlatform.system}
      or (throw "ntn: unsupported platform ${stdenv.hostPlatform.system}");
in
stdenv.mkDerivation {
  pname = "ntn";
  inherit version;

  src = fetchurl {
    url = "https://ntn.dev/releases/v${version}/ntn-${selected.target}.tar.gz";
    inherit (selected) sha256;
  };

  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall
    install -Dm0755 ntn $out/bin/ntn
    runHook postInstall
  '';

  meta = with lib; {
    description = "Notion CLI";
    homepage = "https://ntn.dev";
    license = licenses.unfree;
    platforms = builtins.attrNames sources;
    mainProgram = "ntn";
  };
}
