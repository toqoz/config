{ lanzaboote, lib, ... }:
{
  imports = [ lanzaboote.nixosModules.lanzaboote ];

  # lanzaboote takes over the systemd-boot settings.
  boot.loader.systemd-boot.enable = lib.mkForce false;
  boot.lanzaboote = {
    enable = true;
    pkiBundle = "/var/lib/sbctl";
  };

  # Entering Setup Mode also erased the firmware's list of revoked boot loaders
  # (dbx). fwupd puts it back and keeps it current. A dbx update changes PCR 7,
  # so the TPM PIN has to be enrolled again after one.
  services.fwupd.enable = true;
}
