{ config, lib, ... }:
let
  target = "${config.xdg.configHome}/karabiner/karabiner.json";
in
{
  # Karabiner-Elements 17 warns when karabiner.json is not writable, so a
  # read-only store symlink is not enough. Install a writable copy instead;
  # the repo file stays the source of truth and overwrites GUI edits on switch.
  # Review GUI edits before switching with:
  #   diff ~/.config/karabiner/karabiner.json home/karabiner/karabiner.json
  home.activation.installKarabinerConfig = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
    target=${lib.escapeShellArg target}
    if ! [ -f "$target" ] || [ -L "$target" ] || ! cmp -s ${./karabiner.json} "$target"; then
      run mkdir -p "$(dirname "$target")"
      run install -m 600 ${./karabiner.json} "$target.tmp"
      run mv -f "$target.tmp" "$target"
    fi
  '';
}
