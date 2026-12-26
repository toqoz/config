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
      description = "Port of `dashboard_listen` in `configFile`; joining also uses it.";
    };

    wireguardPort = mkOption {
      type = types.port;
      default = 51820;
      description = "UDP port that joined machines tunnel to.";
    };

    tailnetInterface = mkOption {
      type = types.str;
      default = "tailscale0";
      description = "The only interface on which the ports are open.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = config.networking.firewall.enable;
        message = "services.clawpatrol relies on the firewall to keep its ports off non-tailnet interfaces.";
      }
    ];

    networking.firewall.interfaces.${cfg.tailnetInterface} = {
      allowedTCPPorts = [ cfg.dashboardPort ];
      allowedUDPPorts = [ cfg.wireguardPort ];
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
        # is told to stop them. Three parallel 180 MB clones peaked at 756 MB
        # without a limit and stay below 285 MB with 256MiB.
        GOMEMLIMIT = "192MiB";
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
        MemoryHigh = "256M";
        MemoryMax = "320M";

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
