{ lib, stdenvNoCC, fetchurl, unzip }:

stdenvNoCC.mkDerivation rec {
  pname = "kanary";
  version = "5.0.1";

  src = fetchurl {
    url = "https://distro.kanary.to/releases/Kanary-${version}.zip";
    hash = "sha256-6tsjANMIn9DEqxXlEki5lok2BxuScVeo6JmpzhgNiSE=";
  };

  nativeBuildInputs = [ unzip ];
  dontUnpack = true;
  # Keep the upstream code signature intact.
  dontFixup = true;

  installPhase = ''
    runHook preInstall
    mkdir -p "$out/Applications"
    unzip -q "$src" 'Kanary.app/*' -d "$out/Applications"
    runHook postInstall
  '';

  meta = {
    description = "Mac menu bar assistant with local transcription and voice input";
    homepage = "https://kanary.to/";
    license = lib.licenses.unfree;
    platforms = [ "aarch64-darwin" ];
  };
}
