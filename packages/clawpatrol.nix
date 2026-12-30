{ lib, stdenvNoCC, fetchurl }:

let
  version = "0.5.16";

  # Upstream's release binaries, with the hashes from the SHA256SUMS file of the
  # same release.
  sources = {
    x86_64-linux = {
      name = "clawpatrol-linux-amd64";
      hash = "sha256-UzjETc/jwFmwHmQjP6W9lEDYCq7NjSjeKyxh+WkmdAc=";
    };
    aarch64-linux = {
      name = "clawpatrol-linux-arm64";
      hash = "sha256-zeboswBJsqgklIfXHqApJx6Kj+4DxVdW9PtHSZa+qQg=";
    };
    aarch64-darwin = {
      name = "clawpatrol-darwin-arm64";
      hash = "sha256-GcplrWIQ5vbZIhs1khAOyFdPvn2MzqOiJvvg+ebtSL0=";
    };
  };
  source = sources.${stdenvNoCC.hostPlatform.system}
    or (throw "clawpatrol: unsupported platform ${stdenvNoCC.hostPlatform.system}");
in
stdenvNoCC.mkDerivation {
  pname = "clawpatrol";
  inherit version;

  src = fetchurl {
    url = "https://github.com/denoland/clawpatrol/releases/download/v${version}/${source.name}";
    inherit (source) hash;
  };

  dontUnpack = true;
  # Keep the upstream code signature intact.
  dontFixup = true;

  installPhase = ''
    runHook preInstall
    install -Dm0755 "$src" "$out/bin/clawpatrol"
    runHook postInstall
  '';

  meta = {
    description = "Proxy that injects credentials for AI agents and applies rules to their requests";
    homepage = "https://clawpatrol.dev/";
    license = lib.licenses.mit;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    platforms = lib.attrNames sources;
    mainProgram = "clawpatrol";
  };
}
