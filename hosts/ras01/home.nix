# User-level profile for ras01, applied by Home Manager.
{ osConfig, pkgs, ... }:
let
  vars = import ../../vars;
in
{
  imports = [ ../../home/linux-base.nix ];
  home.packages = [ pkgs.python3 ];
  home.file.".config/versitygw/config".text = ''
    [profile ${osConfig.networking.hostName}]
    region = us-east-1
    endpoint_url = http://${vars.hosts.ras01}:${toString vars.objectStorage.s3Port}
  '';
}
