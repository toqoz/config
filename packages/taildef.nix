{
  buildGoModule,
  fetchFromGitHub,
  lib,
}:

buildGoModule rec {
  pname = "taildef";
  version = "0-unstable-2026-12-18";

  # No release tags yet; pin the commit that main pointed at. Refresh `rev`,
  # `hash`, and `vendorHash` together when bumping.
  src = fetchFromGitHub {
    owner = "toqoz";
    repo = "taildef";
    rev = "b7038c30b4d47bbd8fdbdc8420b86eba23b92008";
    hash = "sha256-l1/zrSkbo8p7pUF0c/Mp68kHG5b0q8RV79bzpQd4dd8=";
  };

  vendorHash = "sha256-3m1a3v3Wz8rM+OfRptLL77iKLmdJVN4IIlm+QYK/kSg=";

  subPackages = [ "cmd/taildef" ];

  # `version` in cmd/taildef is set at link time; without it the binary falls
  # back to Go build information, which is absent for a vendored Nix build.
  ldflags = [ "-X main.version=${version}" ];

  meta = {
    description = "Declarative tailnet management without state files";
    homepage = "https://github.com/toqoz/taildef";
    license = lib.licenses.bsd3;
    mainProgram = "taildef";
  };
}
