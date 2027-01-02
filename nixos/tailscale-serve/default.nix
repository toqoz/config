# Declarative `tailscale serve` entries for NixOS hosts. Each entry owns a
# systemd oneshot that re-asserts its Serve configuration after tailscaled
# starts, because tailscaled can be active before its backend reaches Running.
{ config, lib, pkgs, ... }:
let
  cfg = config.services.tailscaleServe;
  inherit (lib) mkIf mkOption types;
  tailscale = lib.getExe pkgs.tailscale;
in
{
  options.services.tailscaleServe = mkOption {
    default = { };
    description = ''
      Tailnet HTTPS proxies or file servers, one systemd oneshot per entry
      (`tailscale serve --bg --https=<port> <target>`).
    '';
    type = types.attrsOf (types.submodule {
      options = {
        port = mkOption {
          type = types.port;
          description = "HTTPS port on the tailnet.";
        };

        target = mkOption {
          type = types.nullOr types.str;
          default = null;
          description = ''
            Serve target. Defaults to `http://127.0.0.1:<port>`. A path serves
            a directory.
          '';
        };
      };
    });
  };

  config = mkIf (cfg != { }) {
    assertions = [
      {
        assertion = config.services.tailscale.enable;
        message = "services.tailscaleServe needs services.tailscale.enable.";
      }
    ];

    systemd.services = lib.mapAttrs'
      (name: serve:
        let
          target =
            if serve.target == null then
              "http://127.0.0.1:${toString serve.port}"
            else
              serve.target;
        in
        lib.nameValuePair "tailscale-serve-${name}" {
          description = "Serve ${name} over tailnet HTTPS";
          wantedBy = [ "multi-user.target" ];
          wants = [ "tailscaled.service" ];
          after = [ "tailscaled.service" ];
          startLimitIntervalSec = 0;
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            Restart = "on-failure";
            RestartSec = "5s";
            ExecStart = "${tailscale} serve --bg --yes --https=${toString serve.port} ${target}";
            ExecStop = "${tailscale} serve --https=${toString serve.port} off";
          };
        })
      cfg;
  };
}
