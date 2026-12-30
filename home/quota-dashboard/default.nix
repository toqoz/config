{ config, lib, pkgs, ... }:
let
  cfg = config.my.quotaDashboard;
  stateDir = "${config.xdg.stateHome}/quota-dashboard";
  dataDir = "${config.xdg.dataHome}/quota-dashboard";

  composeText = ''
    services:
      otel-lgtm:
        image: ${cfg.stack.image}
        container_name: quota-otel-lgtm
        restart: unless-stopped
        ports:
          # Loopback only; the tailnet reaches it through Tailscale Serve,
          # which terminates HTTPS with the tailnet certificate.
          - "127.0.0.1:${toString cfg.stack.grafanaPort}:3000"
          - "0.0.0.0:${toString cfg.stack.otlpGrpcPort}:4317"
          - "0.0.0.0:${toString cfg.stack.otlpHttpPort}:4318"
          # Loopback only, for the quota API and local debugging.
          - "127.0.0.1:9090:9090"
        environment:
          - PROMETHEUS_EXTRA_ARGS=--storage.tsdb.retention.time=${cfg.stack.retention}
          # Read-only browsing for anything that can reach the host. Password
          # login is disabled because the admin/admin default would otherwise
          # allow dashboard edits from the local network; dashboards are
          # provisioned from this repository instead.
          - GF_AUTH_ANONYMOUS_ENABLED=true
          - GF_AUTH_ANONYMOUS_ORG_ROLE=Viewer
          - GF_AUTH_BASIC_ENABLED=false
          - GF_AUTH_DISABLE_LOGIN_FORM=true
${lib.optionalString (cfg.stack.rootUrl != "") "          - GF_SERVER_ROOT_URL=${cfg.stack.rootUrl}\n"}
        volumes:
          - ${dataDir}/data:/data
          - ${./dashboards}:/otel-lgtm/grafana/dashboards/quota:ro
          - ${./provider.yaml}:/otel-lgtm/grafana/conf/provisioning/dashboards/quota-provider.yaml:ro
  '';

  compose = pkgs.writeText "quota-dashboard-compose.yaml" composeText;

  # Colima starts at login too. Its Docker socket takes a while to appear, and
  # Docker can answer before the VM has DNS, so repeat until compose succeeds.
  stackUp = pkgs.writeShellScript "quota-dashboard-stack-up" ''
    set -euo pipefail
    docker_bin=${lib.getExe config.services.colima.dockerPackage}
    export DOCKER_HOST=${lib.escapeShellArg config.home.sessionVariables.DOCKER_HOST}
    # The image is public. An empty configuration keeps the pull away from the
    # login Keychain, which ~/.docker/config.json may point to.
    export DOCKER_CONFIG=${lib.escapeShellArg "${stateDir}/docker"}
    mkdir -p "$DOCKER_CONFIG"

    for _ in $(seq 1 60); do
      if "$docker_bin" info >/dev/null 2>&1 &&
        "$docker_bin" compose --project-name quota-dashboard --file ${compose} up --detach --remove-orphans; then
        exit 0
      fi
      sleep 5
    done
    echo "quota-dashboard: gave up; the next run is within 10 minutes" >&2
    exit 1
  '';

  tailscaleServe = pkgs.callPackage ../../packages/tailscale-serve.nix {
    tailscale = config.my.tailscale.cli;
  };

  # `tailscale serve` publishes the loopback-only Grafana over HTTPS on the
  # tailnet, so no certificate needs to be managed here.
  serveScript = pkgs.writeShellScript "quota-serve" ''
    set -euo pipefail
    ${tailscaleServe} ${toString cfg.stack.grafanaPort}
    ${lib.optionalString cfg.api.enable "${tailscaleServe} ${toString cfg.api.port}"}
  '';

  apiScript = pkgs.writeShellScript "quota-api" ''
    exec ${pkgs.python3}/bin/python3 -B ${./api.py}
  '';
in
{
  options.my.quotaDashboard = {
    enable = lib.mkEnableOption "AI subscription quota collection";

    host = lib.mkOption {
      type = lib.types.str;
      description = "`host.name` resource attribute attached to collected metrics.";
    };

    endpoint = lib.mkOption {
      type = lib.types.str;
      default = if cfg.stack.enable then
        "http://127.0.0.1:${toString cfg.stack.otlpHttpPort}/v1/metrics"
      else
        "http://forge01:${toString cfg.stack.otlpHttpPort}/v1/metrics";
      defaultText = lib.literalExpression ''
        if stack.enable then
          "http://127.0.0.1:<stack.otlpHttpPort>/v1/metrics"
        else
          "http://forge01:<stack.otlpHttpPort>/v1/metrics"
      '';
      description = "OTLP/HTTP metrics endpoint the collector posts to.";
    };

    interval = lib.mkOption {
      type = lib.types.ints.positive;
      default = 60;
      description = "Seconds between collection passes.";
    };

    api = {
      enable = lib.mkEnableOption "the read-only quota JSON API";

      port = lib.mkOption {
        type = lib.types.port;
        default = 3371;
        description = "Loopback port for the quota API; the tailnet reaches it through Tailscale Serve on the same port.";
      };
    };

    stack = {
      enable = lib.mkEnableOption "the local Grafana + otel-lgtm stack";

      image = lib.mkOption {
        type = lib.types.str;
        default = "grafana/otel-lgtm:0.41.0";
        description = "Pinned image tag; `latest` is intentionally not used.";
      };

      grafanaPort = lib.mkOption {
        type = lib.types.port;
        default = 3370;
        description = "Loopback port for the Grafana UI; the tailnet reaches it through Tailscale Serve.";
      };

      tailscaleServe = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Publish Grafana over HTTPS on the tailnet with Tailscale Serve, keeping its own port in the URL.";
      };

      rootUrl = lib.mkOption {
        type = lib.types.str;
        default = "";
        description = "Grafana `root_url`; set it to the tailnet HTTPS URL so generated links use HTTPS.";
      };

      composeText = lib.mkOption {
        type = lib.types.str;
        readOnly = true;
        default = composeText;
        description = "Generated compose definition, exposed for checks.";
      };

      otlpGrpcPort = lib.mkOption {
        type = lib.types.port;
        default = 43170;
        description = "Host port for OTLP/gRPC (forwarded to the container's 4317).";
      };

      otlpHttpPort = lib.mkOption {
        type = lib.types.port;
        default = 43180;
        description = "Host port for OTLP/HTTP (forwarded to the container's 4318).";
      };

      retention = lib.mkOption {
        type = lib.types.str;
        default = "90d";
        description = "Prometheus retention for the embedded time-series database.";
      };
    };
  };

  config = lib.mkIf cfg.enable {
    home.activation.prepareQuotaDashboardState = lib.hm.dag.entryBefore [ "setupLaunchAgents" ] (
      ''
        umask 077
        mkdir -p ${lib.escapeShellArg stateDir}
        chmod 700 ${lib.escapeShellArg stateDir}
      ''
      + lib.optionalString cfg.stack.enable ''
        mkdir -p ${lib.escapeShellArg "${dataDir}/data"}
      ''
    );

    launchd.agents.quota-collector = {
      enable = true;
      domain = "gui";
      config = {
        ProgramArguments = [
          "${pkgs.python3}/bin/python3"
          "-B"
          "${./collector.py}"
        ];
        EnvironmentVariables = {
          HOME = config.home.homeDirectory;
          PATH = "/usr/bin:/bin:/usr/sbin:/sbin:${config.home.profileDirectory}/bin";
          QUOTA_HOST = cfg.host;
          QUOTA_ENDPOINT = cfg.endpoint;
          QUOTA_STATE_FILE = "${stateDir}/collector-state.json";
          QUOTA_INTERVAL = toString cfg.interval;
        };
        RunAtLoad = true;
        KeepAlive = true;
        ThrottleInterval = 30;
        ProcessType = "Background";
        Umask = 63;
        StandardErrorPath = "${stateDir}/collector.log";
      };
    };

    assertions = [
      {
        assertion = !cfg.api.enable || cfg.stack.enable;
        message = "The quota API reads the local Prometheus, so it requires the aggregation stack.";
      }
    ];

    launchd.agents.quota-api = lib.mkIf cfg.api.enable {
      enable = true;
      domain = "user";
      config = {
        ProgramArguments = [ "${apiScript}" ];
        EnvironmentVariables = {
          QUOTA_API_PORT = toString cfg.api.port;
          QUOTA_PROMETHEUS_URL = "http://127.0.0.1:9090";
          PATH = "/usr/bin:/bin:/usr/sbin:/sbin:${config.home.profileDirectory}/bin";
        };
        RunAtLoad = true;
        KeepAlive = true;
        ThrottleInterval = 10;
        ProcessType = "Background";
        Umask = 63;
        StandardOutPath = "${stateDir}/api.log";
        StandardErrorPath = "${stateDir}/api.log";
      };
    };

    launchd.agents.quota-serve = lib.mkIf (cfg.stack.enable && cfg.stack.tailscaleServe) {
      enable = true;
      domain = "user";
      config = {
        ProgramArguments = [ "${serveScript}" ];
        RunAtLoad = true;
        KeepAlive = false;
        # Re-assert the proxy after a Tailscale login or tunnel restart.
        StartInterval = 600;
        ThrottleInterval = 60;
        ProcessType = "Background";
        Umask = 63;
        StandardOutPath = "${stateDir}/grafana-serve.log";
        StandardErrorPath = "${stateDir}/grafana-serve.log";
      };
    };

    launchd.agents.quota-otel-lgtm = lib.mkIf cfg.stack.enable {
      enable = true;
      domain = "gui";
      config = {
        ProgramArguments = [ "${stackUp}" ];
        RunAtLoad = true;
        KeepAlive = false;
        # Re-converge periodically so a failed start (Colima still booting)
        # recovers without a login, and a removed container comes back.
        StartInterval = 600;
        ThrottleInterval = 60;
        ProcessType = "Background";
        Umask = 63;
        StandardOutPath = "${stateDir}/otel-lgtm.log";
        StandardErrorPath = "${stateDir}/otel-lgtm.log";
      };
    };
  };
}
