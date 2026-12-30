# git and gh choose the account from the repository, not from the shell: git by
# its own includeIf, gh by a wrapper that takes the place of the gh command.
# Editors, coding agents, and scripts therefore need no setup of their own.
#
# scripts/install-git-identity.sh writes the files below ~/.config/nix-contexts
# during system activation. See docs/decisions/008.
{ config, lib, pkgs, ... }:
let
  ids = [ "0" "1" "2" "3" ];
  inherit (import ../lib/scripts.nix { inherit lib pkgs; }) replaceCommand;
in
{
  options.my.gitIdentities.gh = lib.mkOption {
    type = lib.types.str;
    default = lib.getExe pkgs.gh;
    defaultText = lib.literalExpression "lib.getExe pkgs.gh";
    description = ''
      The gh that runs once the account is chosen, with GH_CONFIG_DIR set to that
      account's configuration.
    '';
  };

  config = {
    programs.gh.package = replaceCommand pkgs.gh ./gh.sh {
      gh = config.my.gitIdentities.gh;
      git = lib.getExe pkgs.git;
    };

    programs.git = {
      # The last match wins: a remote decides before the directory does. Git skips
      # files that do not exist, so a host without identities needs no exception.
      includes = lib.concatMap
        (file: map (id: { path = "~/.config/nix-contexts/${id}/git/${file}"; }) ids)
        [ "by-directory" "by-remote" ];
      # Tells the credential helper which repository git is asking about.
      settings.credential."https://github.com".useHttpPath = true;
    };

    xdg.configFile."gh/config.yml".enable = lib.mkForce false;
    home.activation.removeOldGhHosts = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
      run rm -f ${lib.escapeShellArg "${config.xdg.configHome}/gh/hosts.yml"}
    '';
  };
}
