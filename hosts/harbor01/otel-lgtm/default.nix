# The OTel-LGTM stack and quota API. Grafana is published through the
# `svc:grafana` Tailscale Service; the API keeps its host HTTPS port.
{ ... }:
{
  imports = [ ../../../nixos/otel-lgtm ];

  services.otelLgtm = {
    enable = true;
    rootUrl = "https://grafana.tail99f21.ts.net/";
    # Read-only JSON snapshot for scripts and agents:
    # https://harbor01.tail99f21.ts.net:3371/quota
    api.enable = true;
  };
}
