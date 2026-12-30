{ lib, stdenvNoCC, fetchurl, unzip }:

stdenvNoCC.mkDerivation rec {
  pname = "ghalet";
  version = "0.3.0";

  # Upstream's release binary, with the hash from the SHA256SUMS file of the
  # same release. The runner VM on forge01 pins its own deb in
  # darwin/ghalet/lima.yaml.
  src = fetchurl {
    url = "https://github.com/Songmu/ghalet/releases/download/v${version}/ghalet_v${version}_darwin_arm64.zip";
    hash = "sha256-+9BICg6NbA3bJw+0v88CNrg2RVyZnCvPjSElbg6+bGk=";
  };

  nativeBuildInputs = [ unzip ];
  # Keep the upstream code signature intact.
  dontFixup = true;

  installPhase = ''
    runHook preInstall
    install -Dm0755 ghalet "$out/bin/ghalet"
    runHook postInstall
  '';

  meta = {
    description = "Lightweight controller for self-hosted GitHub Actions runners";
    homepage = "https://github.com/Songmu/ghalet";
    license = lib.licenses.mit;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    platforms = [ "aarch64-darwin" ];
    mainProgram = "ghalet";
  };
}
