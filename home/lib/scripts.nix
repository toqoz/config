# Builders for commands written as a shell script in a file of its own.
{ lib, pkgs }:
rec {
  # `file` as a command called `name`, with each @key@ in it replaced by
  # `values.key`.
  script = name: file: values: pkgs.writeShellApplication {
    inherit name;
    text = lib.replaceStrings
      (map (key: "@${key}@") (lib.attrNames values))
      (lib.attrValues values)
      (builtins.readFile file);
  };

  # `package` with its main command replaced by such a script. Completions and
  # manual pages stay next to it.
  replaceCommand = package: file: values:
    let
      command = package.meta.mainProgram;
    in
    pkgs.symlinkJoin {
      name = "${command}-wrapped-${package.version}";
      paths = [ package ];
      postBuild = ''
        rm "$out/bin/${command}"
        ln -s ${lib.getExe (script command file values)} "$out/bin/${command}"
      '';
      inherit (package) version;
      meta.mainProgram = command;
    };
}
