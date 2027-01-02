# Contract of harbor01's OTel-LGTM stack: where it is published, how it stores
# data, and that the quota API reads the stack's loopback Prometheus.
{ pkgs, lib, harbor01 }:
let
  cfg = harbor01.services.otelLgtm;
  container = harbor01.virtualisation.oci-containers.containers.otel-lgtm;
  api = harbor01.systemd.services.quota-api;
  apiServe = harbor01.systemd.services.tailscale-serve-quota-api;
  dashboard = "127.0.0.1:${toString cfg.grafanaPort}";
  prometheus = "127.0.0.1:${toString cfg.prometheusPort}";
in
assert lib.assertMsg (
  harbor01.virtualisation.oci-containers.backend == "podman"
  && container.image == cfg.image
  && lib.hasPrefix "docker.io/" container.image
  && !(lib.hasSuffix ":latest" container.image)
  && lib.elem "127.0.0.1:${toString cfg.grafanaPort}:3000" container.ports
  && lib.elem "127.0.0.1:${toString cfg.prometheusPort}:9090" container.ports
  && lib.elem "0.0.0.0:${toString cfg.otlpHttpPort}:4318" container.ports
  && lib.elem "0.0.0.0:${toString cfg.otlpGrpcPort}:4317" container.ports
  && lib.elem "/var/lib/otel-lgtm/data:/data" container.volumes
  && container.environment.GF_SERVER_ROOT_URL == "https://grafana.tail99f21.ts.net/"
  && container.environment.GF_AUTH_ANONYMOUS_ORG_ROLE == "Viewer"
  && container.environment.GF_AUTH_BASIC_ENABLED == "false"
  && lib.hasPrefix "--storage.tsdb.retention.time=" container.environment.PROMETHEUS_EXTRA_ARGS
) "harbor01 must host the pinned otel-lgtm stack with private Grafana and Prometheus ports, tailnet OTLP ports, and its data on /var/lib/otel-lgtm";
assert lib.assertMsg (
  harbor01.services.tailscale.serve.enable
  && harbor01.services.tailscale.serve.services.grafana.endpoints
    == { "tcp:443" = "tls-terminated-tcp://${dashboard}"; }
) "Grafana must be published through the svc:grafana Tailscale Service on port 443";
assert lib.assertMsg (
  api.enable
  && lib.elem "QUOTA_API_PORT=${toString cfg.api.port}" api.serviceConfig.Environment
  && lib.elem "QUOTA_PROMETHEUS_URL=http://${prometheus}" api.serviceConfig.Environment
  && api.serviceConfig.DynamicUser
  && !(lib.hasInfix "0.0.0.0" api.serviceConfig.ExecStart)
) "the quota API must run as a dynamic user and read the stack's loopback Prometheus";
assert lib.assertMsg (
  harbor01.networking.firewall.interfaces.${cfg.tailnetInterface}.allowedTCPPorts
    == [ cfg.api.port ]
  && !(lib.elem cfg.api.port harbor01.networking.firewall.allowedTCPPorts)
) "the quota API HTTPS port must be open on the tailnet interface only";
assert lib.assertMsg (
  apiServe.enable
  && lib.elem "tailscale-serve.service" apiServe.partOf
  && lib.hasInfix "https=${toString cfg.api.port}" apiServe.serviceConfig.ExecStart
  && lib.hasInfix "http://127.0.0.1:${toString cfg.api.port}" apiServe.serviceConfig.ExecStart
) "the quota API must be republished after Tailscale Serve configuration changes";
pkgs.runCommand "harbor01-otel-lgtm-contract" { } ''
  touch "$out"
''
