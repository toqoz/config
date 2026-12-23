{ ... }:
{
  my.apps.rex.appId = "com.superlogical.rex";

  # The app bundles Rex Server; there is no server-only build for macOS, so
  # every host installs the same cask. The cask also links the `rex` CLI into
  # the Homebrew prefix, which is on PATH for the non-interactive SSH sessions
  # that `ssh://` remote hosts start. Hosts reach each other over Tailscale
  # SSH (darwin/tailscaled.nix) rather than Rex's pairing or built-in
  # Tailscale, both of which stay off by default.
  homebrew.casks = [ "rex-app" ];

  system.defaults.CustomUserPreferences."com.superlogical.rex" = {
    # Vertical tabs live in the sidebar, so the sidebar's side sets theirs.
    "Workspace.tabStyle" = "vertical";
    "Workspace.sidebarPosition" = "left";
  };
}
