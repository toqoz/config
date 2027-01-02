{
  buildGoModule,
  fetchFromGitHub,
  lib,
}:

buildGoModule rec {
  pname = "ghalet";
  version = "0.3.0";

  # Fork pin carrying the macOS runner symlink permission fix. Replace with
  # upstream once the fix is released; the runner VM on forge01 pins its own
  # deb in darwin/ghalet/lima.yaml.
  src = fetchFromGitHub {
    owner = "toqoz";
    repo = "ghalet";
    rev = "90b875aae0d16b625656475f4916bbd696ea5f23";
    hash = "sha256-tIWFbB1Dlhe+Z72FoSKrdfQhC2ke5CgflLZ58rQm6v8=";
  };

  vendorHash = "sha256-1dn3c94Erm2wXiDVnJ/uOmQywfOkdUaScHAiEH60gLY=";

  subPackages = [ "cmd/ghalet" ];

  ldflags = [
    "-s"
    "-w"
    "-X github.com/Songmu/ghalet.Revision=${src.rev}"
  ];

  meta = {
    description = "Lightweight controller for self-hosted GitHub Actions runners";
    homepage = "https://github.com/Songmu/ghalet";
    license = lib.licenses.mit;
    platforms = [ "aarch64-darwin" ];
    mainProgram = "ghalet";
  };
}
