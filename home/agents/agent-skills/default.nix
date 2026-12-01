{ lib, pkgs, hostName, vercel-agent-browser, t3-pstack, ... }:
let
  modern-web-guidance = pkgs.callPackage ../../../packages/modern-web-guidance.nix { };
  modernWebGuidanceBin = "${modern-web-guidance}/bin/modern-web-guidance";
  injectAfterFrontmatter = note: content:
    let
      parts = lib.splitString "\n---\n" content;
    in
    if builtins.length parts >= 2 then
      (builtins.head parts)
      + "\n---\n\n"
      + note
      + "\n"
      + lib.concatStringsSep "\n---\n" (builtins.tail parts)
    else
      note + "\n\n" + content;
  modernWebGuidanceTransform = { original, dependencies }:
    let
      nixUsage = ''
## Local Nix Usage Override

Use this Nix-pinned command instead of `npx`:

```sh
${modernWebGuidanceBin} <command> [args...]
```

The package and its model/assets are pinned by Nix, so do not install or fetch it with `npx`.

'';
      rewritten = builtins.replaceStrings [
        "npx -y modern-web-guidance@latest"
        "npx -y modern-web-guidance…"
        "npx.cmd"
        "npx --offline"
        "## Using npx / pnpx"
        "## Using npx"
        "Run `modern-web-guidance` directly with `npx`."
        "using `npx`"
        "with `npx`"
        "pnpx modern-web-guidance@latest"
        "Prefer `pnpx` over `npx` if `pnpm` is available (note: `pnpx` does not use the `-y` flag)."
      ] [
        modernWebGuidanceBin
        modernWebGuidanceBin
        modernWebGuidanceBin
        modernWebGuidanceBin
        "## Using the Nix-pinned command"
        "## Using the Nix-pinned command"
        "Run the Nix-pinned command shown in the local override above."
        "using the Nix-pinned command"
        "with the Nix-pinned command"
        modernWebGuidanceBin
        "Use the Nix-pinned command shown in the local override above."
      ] original;
    in
    injectAfterFrontmatter nixUsage rewritten;
in
{
  imports = [ ./anthropic.nix ];

  home.file.".agents/AGENTS.md".source = ../AGENTS.md;

  home.file.".config/versitygw/config".text = ''
    [profile ${hostName}]
    region = us-east-1
    endpoint_url = http://ras01:7070
  '';

  programs.agent-skills = {
    enable = true;
    sources = {
      t3-pstack = {
        path = t3-pstack;
        subdir = "skills";
      };
      local = {
        path = ../skills;
        filter.maxDepth = 1;
      };
      vercel = {
        path = vercel-agent-browser;
        subdir = "skills";
      };
      # nixpkgs installs only the binary; take the skill from the same
      # tagged source so the CLI and its instructions stay in step.
      ketch = {
        path = pkgs.ketch.src;
        subdir = "skills";
      };
      googlechrome-modern-web-guidance = {
        path = "${modern-web-guidance}/lib/modern-web-guidance";
        subdir = "skills";
      };
    };
    skills = {
      enable = builtins.filter (name: !(builtins.elem name [ "vgw-publish" "vgw-handoff" ]))
        (builtins.attrNames (lib.filterAttrs (_: type: type == "directory") (builtins.readDir ../skills)));
      enableAll = [
        "t3-pstack"
        "vercel"
        "ketch"
      ];
      explicit = lib.genAttrs [ "vgw-publish" "vgw-handoff" ] (name: {
        from = "local";
        path = name;
        transform = { original, dependencies }:
          builtins.replaceStrings [ "@VGW_HOST@" ] [ hostName ] original;
      }) // { modern-web-guidance = {
        from = "googlechrome-modern-web-guidance";
        path = "modern-web-guidance";
        transform = modernWebGuidanceTransform;
      }; };
    };
    targets.agents.enable = true;
    targets.claude.enable = true;
  };
}
