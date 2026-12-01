{ lib, ... }:
{
  # The open-source tailscaled daemon instead of the Tailscale.app GUI.
  # Only this variant can run the Tailscale SSH server on macOS; the
  # standalone and App Store apps cannot. Do not combine this module with
  # darwin/apps/tailscale.nix: two clients on one host fight over the tunnel.
  services.tailscale.enable = true;

  # Tailscale.app's "Install CLI" leaves a /usr/local/bin/tailscale shim that
  # outlives the cask and shadows the daemon's CLI on launchd PATHs (t3code).
  system.activationScripts.postActivation.text = lib.mkAfter ''
    shim=/usr/local/bin/tailscale
    if [ -L "$shim" ] && [[ "$(readlink "$shim")" == *Tailscale.app* ]]; then
      echo "removing stale Tailscale.app CLI shim at $shim" >&2
      rm -f "$shim"
    elif [ ! -L "$shim" ] && [ -f "$shim" ] && grep -q 'Tailscale.app' "$shim"; then
      echo "removing stale Tailscale.app CLI shim at $shim" >&2
      rm -f "$shim"
    fi
  '';
}
