{
  buildGoModule,
  fetchFromGitHub,
  lib,
}:

buildGoModule rec {
  pname = "taildef";
  version = "0-unstable-2027-01-02";

  # No release tags yet; pin the commit that main pointed at. Refresh `rev`,
  # `hash`, and `vendorHash` together when bumping.
  src = fetchFromGitHub {
    owner = "toqoz";
    repo = "taildef";
    rev = "29aba06ca9314338cd464c0ca682a9856d5701af";
    hash = "sha256-mGhaMPWhSZzgO1YQv713KhLw9wWdEHa2rXkku9aYK5k=";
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
