{ pkgs, ... }:
{
  homebrew.brews = [ "lima" ];
  environment.etc."ghalet/lima.yaml".source = ./lima.yaml;
  environment.etc."ghalet/job-started.sh".source = ./job-started.sh;
  environment.etc."ghalet/job-completed.sh".source = ./job-completed.sh;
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
