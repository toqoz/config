# Collect AI subscription quotas and token counts on remilis and forge01, and
# post them to the OTel-LGTM stack on harbor01. The stack, Grafana, and quota
# API live in ../../nixos/otel-lgtm.
{ config, lib, pkgs, ... }:
let
  cfg = config.my.quotaDashboard;
  vars = import ../../vars;
  stateDir = "${config.xdg.stateHome}/quota-dashboard";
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
      default = "http://${vars.otelLgtm.host}:${toString vars.otelLgtm.otlpHttpPort}/v1/metrics";
      description = "OTLP/HTTP metrics endpoint the collector posts to.";
    };

    interval = lib.mkOption {
      type = lib.types.ints.positive;
      default = 60;
      description = "Seconds between collection passes.";
    };
  };

  config = lib.mkIf cfg.enable {
    home.activation.prepareQuotaDashboardState = lib.hm.dag.entryBefore [ "setupLaunchAgents" ] ''
      umask 077
      mkdir -p ${lib.escapeShellArg stateDir}
      chmod 700 ${lib.escapeShellArg stateDir}
    '';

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
  };
}
