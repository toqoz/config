# Contract of ras01's published object directory over tailnet HTTPS. The
# systemd unit is generated from services.tailscaleServe, so the check covers
# the generated command, restart policy, and ordering.
{ pkgs, lib, ras01 }:
let
  cfg = ras01.services.tailscaleServe;
  unit = ras01.systemd.services.tailscale-serve-published;
  service = unit.serviceConfig;
in
assert lib.assertMsg (
  cfg ? published
  && cfg.published.port == 8888
  && cfg.published.target == "/var/lib/versitygw/data/published"
) "ras01 must publish its published object directory on HTTPS port 8888";
assert lib.assertMsg (
  lib.hasInfix "serve --bg --yes --https=8888 /var/lib/versitygw/data/published" service.ExecStart
  && lib.hasInfix "serve --https=8888 off" service.ExecStop
  && service.Type == "oneshot"
  && service.RemainAfterExit
  && service.Restart == "on-failure"
  && service.RestartSec == "5s"
  && unit.startLimitIntervalSec == 0
) "the published serve unit must re-assert the proxy and stop it cleanly";
assert lib.assertMsg (
  lib.elem "tailscaled.service" unit.wants
  && lib.elem "tailscaled.service" unit.after
  && lib.elem "versitygw-reconcile.service" unit.wants
  && lib.elem "versitygw-reconcile.service" unit.after
) "the published serve unit must wait for tailscaled and object-storage reconcile";
assert lib.assertMsg ras01.services.tailscale.enable
  "ras01 must enable Tailscale for services.tailscaleServe";
pkgs.runCommand "ras01-tailscale-serve-contract" { } ''
  touch "$out"
''
