{
  stdenv,
  lib,
  fetchurl,
}:

let
  version = "0.23.31";

  # Pre-built release artifacts published at https://ntn.dev/releases/.
  # No source repository is published (Beta), so we consume the
  # vendor-signed binaries directly. Refresh `version` and each `sha256`
  # together when bumping — the checksums are served alongside the
  # tarballs as `<archive>.tar.gz.sha256`.
  sources = {
    aarch64-darwin = {
      target = "aarch64-apple-darwin";
      sha256 = "b83331f482c43d109e5f5c48b8c5f3c3bf63a06f06844437193801e8f23ef1d5";
    };
    x86_64-darwin = {
      target = "x86_64-apple-darwin";
      sha256 = "15dd7b5475568b4230c3e64233fca4a494f9d748c40403c55a2880604bd81458";
    };
    aarch64-linux = {
      target = "aarch64-unknown-linux-musl";
      sha256 = "0b833b776bfd4fb209f838f02956950f91c282deb54e035b7664abdc05b67544";
    };
    x86_64-linux = {
      target = "x86_64-unknown-linux-musl";
      sha256 = "05158fa909a5f442df158f2a24c12ce4b1abb9f99046c3aedfb471b305d18c68";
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
