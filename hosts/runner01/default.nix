# Mac that only runs GitHub Actions jobs. It skips darwin/base.nix: no GUI apps,
# Homebrew packages, coding agents, or secrets belong here.
{
  username = "admin";

  darwinModule = { ... }:
  {
    imports = [
      ../../darwin/deploy
      ../../darwin/ghalet-macos
      ../../darwin/nix.nix
      ../../darwin/tailscaled.nix
    ];

    nixpkgs.hostPlatform = "aarch64-darwin";
    system.stateVersion = 6;

    networking = {
      hostName = "runner01";
      localHostName = "runner01";
      computerName = "runner01";
    };

    # Jobs run as `runner`, which cannot log in as `deploy`.
    my.nixDeploy = {
      host = "runner01";
      user = "deploy";
      passwordless = true;
    };
  };

  homeModule = { ... }:
  {
    home.stateVersion = "26.05";
  };
}
