# git and gh choose the account from the repository, not from the shell: git by
# its own includeIf, gh by a wrapper that takes the place of the gh command.
# Editors, coding agents, and scripts therefore need no setup of their own.
#
# scripts/install-git-identity.sh writes the files below ~/.config/nix-contexts
# during system activation. See docs/decisions/008.
{ config, lib, pkgs, ... }:
let
  ids = [ "0" "1" "2" "3" ];
  gh = pkgs.writeShellApplication {
    name = "gh";
    text = lib.replaceStrings [ "@gh@" "@git@" ] [ config.my.gitIdentities.gh (lib.getExe pkgs.git) ]
      (builtins.readFile ./gh.sh);
  };
in
{
  options.my.gitIdentities.gh = lib.mkOption {
    type = lib.types.str;
    default = lib.getExe pkgs.gh;
    defaultText = lib.literalExpression "lib.getExe pkgs.gh";
    description = "The gh that runs once the account is chosen.";
  };

  config = {
    # Keeps gh's completions and manual pages next to the wrapper.
    programs.gh.package = pkgs.symlinkJoin {
      name = "gh-by-remote-${pkgs.gh.version}";
      paths = [ pkgs.gh ];
      postBuild = ''
        rm "$out/bin/gh"
        ln -s ${lib.getExe gh} "$out/bin/gh"
      '';
      inherit (pkgs.gh) version;
      meta.mainProgram = "gh";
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
