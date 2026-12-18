{ lib, stdenvNoCC, fetchurl, undmg }:

stdenvNoCC.mkDerivation rec {
  pname = "blender";
  version = "4.5.18";

  src = fetchurl {
    url = "https://download.blender.org/release/Blender4.5/blender-${version}-macos-arm64.dmg";
    hash = "sha256-s9Fwl+euhVAYOJfUp0Vcq7ls+03+nDd9epCF0jxs9Qc=";
  };

  nativeBuildInputs = [ undmg ];
  sourceRoot = ".";
  # Keep the upstream code signature intact.
  dontFixup = true;

  installPhase = ''
    runHook preInstall
    mkdir -p "$out/Applications"
    cp -R Blender.app "$out/Applications/Blender.app"
    runHook postInstall
  '';

  meta = {
    description = "3D creation suite (4.5 LTS)";
    homepage = "https://www.blender.org/";
    license = lib.licenses.gpl2Plus;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    platforms = [ "aarch64-darwin" ];
  };
}
