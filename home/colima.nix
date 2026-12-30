# Docker on both Macs: Colima runs Docker Engine in a Linux VM, and the docker
# CLI comes from Nix. There is no app in /Applications, so a switch never needs
# a password or App Management access to update it.
{ config, lib, pkgs, ... }:
let
  cfg = config.services.colima;
in
{
  services.colima = {
    enable = true;
    profiles.default = {
      isActive = true;
      isService = true;
      setDockerHost = true;
      settings = {
        # Colima ignores the whole file when it names no runtime.
        runtime = "docker";
        cpu = lib.mkDefault 2;
        # GiB. The VM takes memory as it needs it and keeps it until it stops.
        memory = lib.mkDefault 3;
        # GiB, sparse. It can grow later but not shrink.
        disk = 100;
        # Fixed once the VM exists; changing one takes `colima delete` and a switch.
        vmType = "vz";
        mountType = "virtiofs";
        # Only these host directories can be bind-mounted into a container.
        # The store holds files that modules mount, such as Grafana dashboards.
        mounts = [
          { location = config.home.homeDirectory; writable = true; }
          { location = "/nix/store"; writable = false; }
        ];
        network.dnsHosts."host.docker.internal" = "host.lima.internal";
        # ~/.ssh/config belongs to Home Manager.
        sshConfig = false;
      };
    };
  };

  # Home Manager restarts it only after a clean exit. The first start downloads
  # the VM image, so a failure there must be tried again too.
  launchd.agents.colima-default.config = {
    KeepAlive = lib.mkForce true;
    ThrottleInterval = 30;
    # Stopping waits for the containers to shut down.
    ExitTimeOut = 60;
  };

  home.packages = [
    # Includes compose and buildx.
    cfg.dockerPackage
    # `docker login` keeps passwords in the login Keychain through this.
    pkgs.docker-credential-helpers
  ];
}
