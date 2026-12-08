{ ... }:
{
  homebrew.brews = [ "lima" ];
  environment.etc."ghalet/lima.yaml".source = ./lima.yaml;
}
