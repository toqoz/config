{ lib, stdenvNoCC, fetchurl, nodejs, makeWrapper }:

stdenvNoCC.mkDerivation rec {
  pname = "modern-web-guidance";
  version = "1.0.5";

  src = fetchurl {
    url = "https://registry.npmjs.org/${pname}/-/${pname}-${version}.tgz";
    hash = "sha256-0KoZTQdCrFZJo3St70J/BaLPrCkPgB6dToyEyt9Tp1Q=";
  };

  nativeBuildInputs = [ makeWrapper ];

  installPhase = ''
    runHook preInstall

    mkdir -p "$out/lib/${pname}" "$out/bin"
    cp -R . "$out/lib/${pname}/"
    makeWrapper ${lib.getExe nodejs} "$out/bin/modern-web-guidance" \
      --add-flags "$out/lib/${pname}/skills/modern-web-guidance/modern-web.mjs"

    runHook postInstall
  '';

  meta = {
    description = "Search tool for modern web development best practices";
    homepage = "https://github.com/GoogleChrome/modern-web-guidance";
    license = lib.licenses.asl20;
    mainProgram = "modern-web-guidance";
  };
}
