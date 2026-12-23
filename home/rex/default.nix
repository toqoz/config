{ config, ... }:
{
  # Rex reads its key bindings from ~/.config/rex/init.lua. Link the file
  # from the checkout so `rex config reload` picks up edits without a switch.
  xdg.configFile."rex/init.lua".source =
    config.lib.file.mkOutOfStoreSymlink "${config.my.repoPath}/home/rex/init.lua";
}
