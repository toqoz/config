{
  disko.devices.disk.main = {
    type = "disk";
    # By id: sda and the USB stick (sdb) can swap names between boots.
    device = "/dev/disk/by-id/ata-GMK_256GB_AA256GB_AA202607092407";
    content = {
      type = "gpt";
      partitions = {
        # Holds a kernel and initrd per generation; hard to grow later.
        ESP = {
          size = "2G";
          type = "EF00";
          content = {
            type = "filesystem";
            format = "vfat";
            mountpoint = "/boot";
            mountOptions = [ "umask=0077" ];
          };
        };
        luks = {
          size = "100%";
          content = {
            type = "luks";
            name = "cryptroot";
            settings = {
              allowDiscards = true;
              # Asks for the PIN once one is enrolled; falls back to the passphrase.
              crypttabExtraOpts = [ "tpm2-device=auto" ];
            };
            content = {
              type = "filesystem";
              format = "ext4";
              mountpoint = "/";
            };
          };
        };
      };
    };
  };
}
