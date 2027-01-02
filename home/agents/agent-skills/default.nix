{ lib, pkgs, hostName, vercel-agent-browser, t3-pstack, ... }:
let
  vars = import ../../../vars;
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
      # Rules match the upstream SKILL.md text; when a bump rewords it, the
      # leftover check below fails the build instead of shipping npx advice.
      # replaceStrings tries patterns in list order, so whole bullets come
      # before the shorter fragments they contain.
      rules = [
        {
          from = "- **Runner & Permissions**: Prefer `pnpx` over `npx` if `pnpm` is available (`pnpx` does not use `-y`); on Windows, use `npx.cmd`. When requesting tool permissions, allowlist `npx -y modern-web-guidance@latest *` (or `pnpx modern-web-guidance@latest *`) specifically, never bare `npx *` or `pnpx *`.";
          to = "- **Runner & Permissions**: Use the Nix-pinned command shown in the local override above. When requesting tool permissions, allowlist `${modernWebGuidanceBin} *` specifically.";
        }
        {
          from = "- **Sandboxes & Network**: Fetching `modern-web-guidance` requires outbound network access. In sandboxed or approval-gated environments (e.g., Codex, Claude Code), **proactively request approval/allowlisting with network access BEFORE the first execution** to avoid timeouts, and set `NPM_CONFIG_CACHE=/tmp/npm-cache` if `~/.npm` is read-only.";
          to = "- **Sandboxes & Network**: The Nix-pinned command ships its guides and search model, so it needs no package download or network access.";
        }
        {
          from = "- **Offline**: If the command hangs due to being offline, retry with `npx --offline …`.\n";
          to = "";
        }
        { from = "npx -y modern-web-guidance@latest"; to = modernWebGuidanceBin; }
        { from = "## Using npx / pnpx"; to = "## Using the Nix-pinned command"; }
        { from = "with `npx`"; to = "with the Nix-pinned command"; }
      ];
      rewritten = builtins.replaceStrings
        (map (rule: rule.from) rules)
        (map (rule: rule.to) rules)
        original;
    in
    assert lib.assertMsg (!(lib.hasInfix "npx" rewritten))
      "modern-web-guidance: SKILL.md still mentions npx after the Nix rewrite; update the rules in home/agents/agent-skills/default.nix for the new upstream text.";
    injectAfterFrontmatter nixUsage rewritten;
in
{
  imports = [ ./anthropic.nix ];

  home.file.".agents/AGENTS.md".source = ../AGENTS.md;

  home.file.".config/versitygw/config".text = ''
    [profile ${hostName}]
    region = us-east-1
    endpoint_url = http://${vars.hosts.ras01}:${toString vars.objectStorage.s3Port}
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
      # Only remilis installs the binary (home/packages.nix); the skill stays
      # in the shared catalog and points to the install docs when the CLI
      # is missing.
      syno = {
        path = (pkgs.callPackage ../../../packages/syno.nix { }).src;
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
        "syno"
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
