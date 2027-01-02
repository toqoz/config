# GMKtec NucBox G3S (Intel N95)
{ disko, nixos-hardware, pkgs, ... }:
{
  imports = [
    nixos-hardware.nixosModules.common-cpu-intel
    nixos-hardware.nixosModules.common-pc-ssd
    disko.nixosModules.disko
    ./clawpatrol
    ./disk.nix
    ./otel-lgtm
    ./secure-boot.nix
    ../../nixos/base.nix
  ];

  nixpkgs.hostPlatform = "x86_64-linux";
  # The NixOS release at install time. Do not change it later.
  system.stateVersion = "27.05";
  networking.hostName = "harbor01";

  boot.initrd.availableKernelModules = [
    "xhci_pci" "ahci" "nvme" "usb_storage" "usbhid" "sd_mod" "sdhci_pci"
  ];
  hardware.enableRedistributableFirmware = true;

  boot.loader.efi.canTouchEfiVariables = true;
  boot.loader.systemd-boot = {
    enable = true;
    configurationLimit = 8;
    # Keep init=/bin/sh and the like out of the boot menu.
    editor = false;
  };

  networking.useDHCP = false;
  systemd.network = {
    enable = true;
    networks."10-lan" = {
      matchConfig.Driver = "r8169";
      networkConfig.DHCP = "ipv4";
      dhcpV4Config.ClientIdentifier = "mac";
    };
  };

  services.tailscale = {
    enable = true;
    extraUpFlags = [ "--ssh" ];
  };
  services.openssh.enable = false;

  # Unlike ras01: no empty password and no console autologin.
  users.users.nixos = {
    isNormalUser = true;
    extraGroups = [ "wheel" ];
  };

  environment.systemPackages = [ pkgs.sbctl pkgs.tpm2-tools ];
  zramSwap.enable = true;

  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 14d";
  };
}
