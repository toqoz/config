{ config, lib, pkgs, ... }:
let
  tailscale = lib.getExe config.services.tailscale.package;
  timeout = lib.getExe' pkgs.coreutils "timeout";
  operator = lib.escapeShellArg config.system.primaryUser;
in
{
  # The open-source tailscaled daemon instead of the Tailscale.app GUI.
  # Only this variant can run the Tailscale SSH server on macOS; the
  # standalone and App Store apps cannot. Do not install the Tailscale.app
  # cask alongside it: two clients on one host fight over the tunnel.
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

    # Tailscale.app's macsys daemon advertises its LocalAPI over a localhost TCP
    # port recorded in /Library/Tailscale/ipnport, and the CLI prefers that over
    # the daemon's unix socket. The hint outlives the daemon: once the port is
    # released anything may claim it (rapportd took 49168 here), and then every
    # CLI call connects, gets no reply, and blocks until it times out. Removing
    # the hint makes the CLI fall back to /var/run/tailscaled.socket.
    if [ -e /Library/Tailscale/ipnport ]; then
      echo "removing stale Tailscale.app ipnport hint" >&2
      rm -f /Library/Tailscale/ipnport /Library/Tailscale/sameuserproof-*
    fi

    # Login stays manual (`sudo tailscale up`), but the SSH server and the
    # operator that lets the primary user's launch agents manage Serve are
    # this host's intent, so re-assert them on every switch. `set` works
    # before login. The daemon may still be starting on the first switch;
    # retry briefly and warn rather than fail activation. Every attempt is
    # bounded: a CLI that cannot reach the daemon must not hang the switch.
    for attempt in 1 2 3 4 5 6 7 8 9 10; do
      if ts_out=$(${timeout} 15 ${tailscale} set --ssh --operator=${operator} 2>&1); then
        break
      fi
      if [ "$attempt" -eq 10 ]; then
        echo "warning: could not enable Tailscale SSH: $ts_out" >&2
        echo "run: sudo tailscale set --ssh --operator=${operator}" >&2
      else
        sleep 1
      fi
    done
  '';
}
