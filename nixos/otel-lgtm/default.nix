# The Grafana OTel-LGTM stack (Grafana, Prometheus, Loki, Tempo, Pyroscope, and
# the OpenTelemetry Collector) plus the read-only quota JSON API that reads its
# Prometheus. See ../../home/quota-dashboard/README.md for operations.
{ config, lib, pkgs, ... }:
let
  cfg = config.services.otelLgtm;
  inherit (lib) mkOption types;

  stateDir = "/var/lib/otel-lgtm";
  dataDir = "${stateDir}/data";

  dashboards = ../../home/quota-dashboard/dashboards;
  provider = ../../home/quota-dashboard/provider.yaml;
in
{
  options.services.otelLgtm = {
    enable = lib.mkEnableOption "the Grafana OTel-LGTM stack";

    image = mkOption {
      type = types.str;
      default = "docker.io/grafana/otel-lgtm:0.41.0";
      description = "Pinned image tag; `latest` is intentionally not used.";
    };

    grafanaPort = mkOption {
      type = types.port;
      default = 3370;
      description = "Loopback port for the Grafana UI; Tailscale Serve publishes it.";
    };

    rootUrl = mkOption {
      type = types.str;
      default = "";
      description = "Grafana `root_url`; set it to the tailnet HTTPS URL so generated links use HTTPS.";
    };

    otlpGrpcPort = mkOption {
      type = types.port;
      default = 43170;
      description = "Host port for OTLP/gRPC (forwarded to the container's 4317).";
    };

    otlpHttpPort = mkOption {
      type = types.port;
      default = 43180;
      description = "Host port for OTLP/HTTP (forwarded to the container's 4318).";
    };

    prometheusPort = mkOption {
      type = types.port;
      default = 9090;
      description = "Loopback port for the embedded Prometheus (forwarded to the container's 9090).";
    };

    retention = mkOption {
      type = types.str;
      default = "90d";
      description = "Prometheus retention for the embedded time-series database.";
    };

    tailscaleService = mkOption {
      type = types.str;
      default = "grafana";
      description = ''
        Tailscale Service, without `svc:`, that publishes Grafana on port 443.
        The tailnet has to define it and let this host serve it.
      '';
    };

    tailnetInterface = mkOption {
      type = types.str;
      default = "tailscale0";
      description = "The only interface on which the quota API HTTPS port is open.";
    };

    api = {
      enable = lib.mkEnableOption "the read-only quota JSON API";

      port = mkOption {
        type = types.port;
        default = 3371;
        description = "Loopback port for the quota API; Tailscale Serve publishes it on the same port.";
      };

      tailscaleServe = mkOption {
        type = types.bool;
        default = true;
        description = "Publish the quota API over HTTPS on the tailnet with Tailscale Serve.";
      };
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = !cfg.api.enable || cfg.api.tailscaleServe;
        message = "services.otelLgtm.api is loopback-only; enable tailscaleServe to make it reachable.";
      }
    ];

    # Keep the TSDB and Grafana state on the encrypted root filesystem. The
    # container runs as root, so the directory stays private to root.
    systemd.tmpfiles.rules = [
      "d ${stateDir} 0700 root root -"
      "d ${dataDir} 0700 root root -"
    ];

    # Podman publishes ports through its own NAT rules, so the loopback ports
    # are the only ones that stay off the local network. OTLP has to accept
    # connections from the tailnet collectors on forge01 and remilis.
    virtualisation.oci-containers.backend = "podman";
    virtualisation.oci-containers.containers.otel-lgtm = {
      inherit (cfg) image;
      ports = [
        "127.0.0.1:${toString cfg.grafanaPort}:3000"
        "0.0.0.0:${toString cfg.otlpGrpcPort}:4317"
        "0.0.0.0:${toString cfg.otlpHttpPort}:4318"
        "127.0.0.1:${toString cfg.prometheusPort}:9090"
      ];
      environment = {
        PROMETHEUS_EXTRA_ARGS = "--storage.tsdb.retention.time=${cfg.retention}";
        # Read-only browsing for anything that can reach the host. Password
        # login is disabled because the admin/admin default would otherwise
        # allow dashboard edits from the local network; dashboards are
        # provisioned from this repository instead.
        GF_AUTH_ANONYMOUS_ENABLED = "true";
        GF_AUTH_ANONYMOUS_ORG_ROLE = "Viewer";
        GF_AUTH_BASIC_ENABLED = "false";
        GF_AUTH_DISABLE_LOGIN_FORM = "true";
      } // lib.optionalAttrs (cfg.rootUrl != "") {
        GF_SERVER_ROOT_URL = cfg.rootUrl;
      };
      volumes = [
        "${dataDir}:/data"
        "${dashboards}:/otel-lgtm/grafana/dashboards/quota:ro"
        "${provider}:/otel-lgtm/grafana/conf/provisioning/dashboards/quota-provider.yaml:ro"
      ];
    };

    # Host Serve listens on the node's tailnet address, so the NixOS firewall
    # has to allow the API port there. The service endpoints are handled by
    # tailscaled's Service VIP and do not need a host firewall rule.
    networking.firewall.interfaces.${cfg.tailnetInterface}.allowedTCPPorts =
      lib.mkIf (cfg.api.enable && cfg.api.tailscaleServe) [ cfg.api.port ];

    # tailscaled terminates TLS and forwards the bytes. An http:// target would
    # make port 443 speak plain HTTP, and https:// expects TLS on the backend.
    services.tailscale.serve = {
      enable = true;
      services.${cfg.tailscaleService}.endpoints."tcp:443" =
        "tls-terminated-tcp://127.0.0.1:${toString cfg.grafanaPort}";
    };
    # This fails until tailscaled has connected, which systemd cannot wait for.
    # mkDefault lets clawpatrol or another Serve user own the same setting.
    systemd.services.tailscale-serve.serviceConfig = {
      Restart = lib.mkDefault "on-failure";
      RestartSec = lib.mkDefault "5s";
    };

    systemd.services.quota-api = lib.mkIf cfg.api.enable {
      description = "Quota dashboard read-only JSON API";
      wantedBy = [ "multi-user.target" ];
      after = [ "podman-otel-lgtm.service" ];
      serviceConfig = {
        ExecStart = "${pkgs.python3}/bin/python3 -B ${../../home/quota-dashboard/api.py}";
        Environment = [
          "QUOTA_API_PORT=${toString cfg.api.port}"
          "QUOTA_PROMETHEUS_URL=http://127.0.0.1:${toString cfg.prometheusPort}"
        ];
        DynamicUser = true;
        Restart = "always";
        RestartSec = 5;
        NoNewPrivileges = true;
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateTmp = true;
        PrivateDevices = true;
        ProtectKernelTunables = true;
        ProtectKernelModules = true;
        ProtectKernelLogs = true;
        ProtectControlGroups = true;
        RestrictAddressFamilies = [ "AF_INET" "AF_INET6" ];
        RestrictNamespaces = true;
        LockPersonality = true;
        MemoryDenyWriteExecute = true;
      };
    };

    # tailscale-serve uses `serve set-config --all`, which replaces the host's
    # own Serve entries. PartOf makes this unit re-add the API port whenever
    # that configuration is rewritten.
    systemd.services.tailscale-serve-quota-api = lib.mkIf (cfg.api.enable && cfg.api.tailscaleServe) {
      description = "Publish the quota API on the tailnet";
      wantedBy = [ "multi-user.target" ];
      wants = [ "tailscaled.service" "tailscale-serve.service" "quota-api.service" ];
      after = [ "tailscaled.service" "tailscale-serve.service" "quota-api.service" ];
      partOf = [ "tailscale-serve.service" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = "${pkgs.tailscale}/bin/tailscale serve --bg --https=${toString cfg.api.port} http://127.0.0.1:${toString cfg.api.port}";
        ExecStop = "${pkgs.tailscale}/bin/tailscale serve --https=${toString cfg.api.port} off";
        Restart = "on-failure";
        RestartSec = "5s";
      };
    };
  };
}
