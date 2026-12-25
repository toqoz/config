{ ... }:
{
  # Thaw — menu bar manager. The `thaw` cask tracks the Thaw 3 line, which
  # requires macOS 27; older hosts would need `thaw-app/tap/thaw@2` instead.
  # The app has its own updater, so Brew leaves it alone.
  homebrew.casks = [ "thaw" ];
}
