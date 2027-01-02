# Mac that only runs GitHub Actions runners. It skips darwin/base.nix: no GUI apps,
# Homebrew packages, coding agents, or secrets belong here.
{
  username = "steward";

  darwinModule = { ... }:
  {
    imports = [
      ../../darwin/deploy
      ../../darwin/ghalet-macos
      ../../darwin/nix.nix
      ../../darwin/tailscaled.nix
    ];

    nixpkgs.hostPlatform = "aarch64-darwin";
    # Remote Login stays off; use Screen Sharing and Tailscale SSH.
    services.openssh.enable = false;
    system.stateVersion = 6;

    networking = {
      hostName = "builder01";
      localHostName = "builder01";
      computerName = "builder01";
    };

    # Neither jobs nor ghalet can log in as `deploy`.
    my.nixDeploy = {
      host = "builder01";
      user = "deploy";
      passwordless = true;
    };
  };

  homeModule = { ... }:
  {
    home.stateVersion = "26.05";
  };
}
