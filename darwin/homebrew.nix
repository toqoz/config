{ ... }:
{
  # Homebrew enablement + global activation policy. Concrete installs
  # (casks, masApps) live with their owning modules — darwin/apps/<app>.nix
  # for apps, darwin/fonts.nix for fonts — and merge in from there.
  homebrew = {
    enable = true;
    brews = [ "portless" ];
    onActivation = {
      autoUpdate = true;
      upgrade = true;
      cleanup = "uninstall";
      # Homebrew also upgrades casks that update themselves once the installed app
      # falls behind. Replacing one can take a password, and a deploy has no
      # terminal to ask for it: the switch then stops with the app half removed.
      extraEnv.HOMEBREW_NO_UPGRADE_AUTO_UPDATES_CASKS = "1";
      # Force cleanup is required for cask rename cleanup; see
      # https://github.com/nix-darwin/nix-darwin/issues/1787
      extraFlags = [
        "--force-cleanup"
      ];
    };
  };
}
