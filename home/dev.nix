# Home Manager profile shared by the development Macs (remilis and forge01).
{ pkgs, llm-agents, hunk, ... }:
{
  imports = [
    ./agents/agent-skills
    ./agents/codex
    ./agents/grokbot-notify
    ./android.nix
    ./asdf
    ./colima.nix
    ./direnv.nix
    ./fzf.nix
    ./gh.nix
    ./git.nix
    ./git-identities
    ./github-gateway
    ./java.nix
    ./pi
    ./repo.nix
    ./rex
    ./scripts.nix
    ./starship
    ./tailscale.nix
    ./tart.nix
    ./ssh.nix
    ./tmux
    ./unfree.nix
    ./xdg-misc.nix
    ./zsh
  ];

  # This value determines the Home Manager release that your configuration is
  # compatible with. This helps avoid breakage when a new Home Manager release
  # introduces backwards incompatible changes.
  #
  # You should not change this value, even if you update Home Manager. If you do
  # want to update the value, then make sure to first check the Home Manager
  # release notes.
  home.stateVersion = "25.11"; # Please read the comment before changing.

  # Let Home Manager install and manage itself.
  programs.home-manager.enable = true;
  programs.zsh = {
    enable = true;
    package = pkgs.emptyDirectory;
  };

  my.unfreePackages = [ "slack" "ntn" ];

  home.file.".npmrc".text = ''
    registry=https://npm.flatt.tech/
  '';

  xdg.configFile."pnpm/config.yaml".text = ''
    registry: https://npm.flatt.tech/
    minimumReleaseAge: 4320
  '';

  xdg.configFile."hunk/config.toml".text = ''
    theme = "catppuccin-latte"
  '';

  home.packages = with pkgs; [
    awscli2
    age
    sops
    ghq
    pnpm
    mariadb.client
    slack
    (callPackage ../packages/ntn.nix { })
    ketch
    gws
    llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.agent-browser
    ripgrep
    fd
    git-wt
    hunk.packages.${pkgs.stdenv.hostPlatform.system}.default
    # Generates .xcodeproj from a project spec; Xcode is installed manually.
    xcodegen
    openssh
    wget
    # Rust toolchain manager; projects pin versions via rust-toolchain.toml.
    rustup
    llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.codex
  ];
}
