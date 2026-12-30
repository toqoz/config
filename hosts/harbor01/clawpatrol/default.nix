# GitHub gateway for the machines that use gh and git. The policy and the
# reasons for its rules are in ./gateway.hcl.
{ ... }:
{
  imports = [ ../../../nixos/clawpatrol ];

  services.clawpatrol = {
    enable = true;
    configFile = ./gateway.hcl;
  };
}
