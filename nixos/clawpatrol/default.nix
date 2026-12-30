# Claw Patrol gateway: a proxy that holds credentials for agents on other
# machines and applies the rules of `configFile` to their requests. Run no agent
# on this host: anything that can become root here can read every token.
{ config, lib, pkgs, ... }:
let
  cfg = config.services.clawpatrol;
  inherit (lib) mkOption types;

  stateDir = "/var/lib/clawpatrol";

  # A broken policy fails the build instead of stopping the gateway on switch.
  configFile = pkgs.runCommand "clawpatrol-gateway.hcl" { } ''
    ${lib.getExe cfg.package} validate ${cfg.configFile}
    cp ${cfg.configFile} "$out"
  '';

  start = pkgs.writeShellApplication {
    name = "clawpatrol-start";
    runtimeInputs = [ pkgs.coreutils ];
    text = lib.replaceStrings [ "@clawpatrol@" "@config@" ]
      [ (lib.getExe cfg.package) "${configFile}" ]
      (builtins.readFile ./start.sh);
  };
in
{
  options.services.clawpatrol = {
    enable = lib.mkEnableOption "the Claw Patrol gateway";

    package = mkOption {
      type = types.package;
      default = pkgs.callPackage ../../packages/clawpatrol.nix { };
      defaultText = lib.literalExpression "pkgs.callPackage ../../packages/clawpatrol.nix { }";
      description = "Claw Patrol package.";
    };

    configFile = mkOption {
      type = types.path;
      description = ''
        Policy in HCL. It must set `state_dir` to ${stateDir} and may hold no
        secret, because it lands in the Nix store.
      '';
    };

    dashboardPort = mkOption {
      type = types.port;
      default = 8080;
      description = "Loopback port of `dashboard_listen` in `configFile`; joining also uses it.";
    };

    tailscaleService = mkOption {
      type = types.str;
      default = "clawpatrol";
      description = ''
        Tailscale Service, without `svc:`, that publishes the dashboard on port
        443. The tailnet has to define it and let this host serve it.
      '';
    };

    wireguardPort = mkOption {
      type = types.port;
      default = 51820;
      description = "UDP port that joined machines tunnel to.";
    };

    tailnetInterface = mkOption {
      type = types.str;
      default = "tailscale0";
      description = "The only interface on which the WireGuard port is open.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = config.networking.firewall.enable;
        message = "services.clawpatrol relies on the firewall to keep its WireGuard port off non-tailnet interfaces.";
      }
    ];

    networking.firewall.interfaces.${cfg.tailnetInterface}.allowedUDPPorts = [ cfg.wireguardPort ];

    # tailscaled terminates TLS and forwards the bytes. An http:// target would
    # make port 443 speak plain HTTP, and https:// expects TLS on the backend.
    services.tailscale.serve = {
      enable = true;
      services.${cfg.tailscaleService}.endpoints."tcp:443" =
        "tls-terminated-tcp://127.0.0.1:${toString cfg.dashboardPort}";
    };
    # This fails until tailscaled has connected, which systemd cannot wait for.
    systemd.services.tailscale-serve.serviceConfig = {
      Restart = "on-failure";
      RestartSec = "5s";
    };

    users.users.clawpatrol = {
      isSystemUser = true;
      group = "clawpatrol";
    };
    users.groups.clawpatrol = { };

    systemd.services.clawpatrol = {
      description = "Claw Patrol gateway";
      wantedBy = [ "multi-user.target" ];
      wants = [ "network-online.target" ];
      after = [ "network-online.target" ];
      environment = {
        HOME = stateDir;
        # The WireGuard buffers grow without bound unless the garbage collector
        # is told to stop them. Three parallel 180 MB clones peaked at 756 MB.
        GOMEMLIMIT = "1GiB";
      };
      serviceConfig = {
        User = "clawpatrol";
        Group = "clawpatrol";
        StateDirectory = "clawpatrol";
        StateDirectoryMode = "0700";
        UMask = "0077";
        ExecStart = lib.getExe start;
        Restart = "always";
        RestartSec = 5;
        MemoryHigh = "1536M";
        MemoryMax = "2G";

        CapabilityBoundingSet = "";
        NoNewPrivileges = true;
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateTmp = true;
        PrivateDevices = true;
        ProtectClock = true;
        ProtectControlGroups = true;
        ProtectHostname = true;
        ProtectKernelLogs = true;
        ProtectKernelModules = true;
        ProtectKernelTunables = true;
        ProtectProc = "invisible";
        LockPersonality = true;
        MemoryDenyWriteExecute = true;
        RestrictNamespaces = true;
        RestrictRealtime = true;
        RestrictSUIDSGID = true;
        RestrictAddressFamilies = [ "AF_INET" "AF_INET6" "AF_UNIX" "AF_NETLINK" ];
        SystemCallArchitectures = "native";
        SystemCallFilter = [ "@system-service" "~@privileged" ];
      };
    };
  };
}
