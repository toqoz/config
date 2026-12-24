{ config, lib, pkgs, ... }:
{
  home.packages = with pkgs; [
    vscode
    code-cursor
  ];

  my.unfreePackages = [
    "vscode"
    "cursor"
  ];

  home.file."Library/Application Support/Cursor/User/settings.json".source =
    lib.mkIf pkgs.stdenv.hostPlatform.isDarwin (
      config.lib.file.mkOutOfStoreSymlink
        "${config.my.repoPath}/home/vscode-family/cursor-settings.jsonc"
    );
}
