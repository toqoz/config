{ config, ... }:
{
  # Rex reads its key bindings from ~/.config/rex/init.lua. Link the file
  # from the checkout so `rex config reload` picks up edits without a switch.
  xdg.configFile."rex/init.lua".source =
    config.lib.file.mkOutOfStoreSymlink "${config.my.repoPath}/home/rex/init.lua";

  # Codex reads hooks from both ~/.codex/hooks.json and inline [hooks] in
  # config.toml. Keep the existing grokbot hooks inline (their trust entries
  # point at config.toml) and put Rex's SessionStart hook in hooks.json, which
  # is the file `rex skill status` checks. The command matches `rex skill setup`
  # exactly so the hook is reported as current.
  #
  # Codex still skips a new hook until it is approved with /hooks, so "current"
  # from `rex skill status` does not mean it is active. This file is a Nix
  # symlink: `rex skill setup` can no longer update it, and future hook changes
  # belong here.
  home.file.".codex/hooks.json".text = builtins.toJSON {
    hooks.SessionStart = [
      {
        hooks = [
          {
            type = "command";
            command = "/bin/sh -c 'rex __internal session-start --agent codex --feature-session-naming=false 2>/dev/null || true'";
            timeout = 5;
            statusMessage = "Loading Rex terminal context";
          }
        ];
      }
    ];
  };
}
