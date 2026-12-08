{ pkgs, ... }:
{
  homebrew.brews = [ "lima" ];
  environment.etc."ghalet/lima.yaml".source = ./lima.yaml;
  environment.systemPackages = [
    (pkgs.writeShellApplication {
      name = "ghalet-vm-setup";
      text = builtins.readFile ./setup.sh;
    })
    (pkgs.writeShellApplication {
      name = "ghalet-vm-resize";
      text = builtins.readFile ./resize.sh;
    })
  ];
}
