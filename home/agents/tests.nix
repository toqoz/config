# Decision matrix for the shared Claude and Codex permission policy. The tests
# compare rendered rules, so a change to the renderer or to an entry that drops
# a denial or changes which client sees it fails here.
{ pkgs }:
let
  lib = pkgs.lib;
  policy = import ./policy {
    inherit lib;
    homeDirectory = "/Users/test";
  };

  claudeBash = words: "Bash(${lib.concatStringsSep " " words} *)";
  codexRule = decision: words:
    "prefix_rule(pattern=[${lib.concatStringsSep ", " (map builtins.toJSON words)}], decision=${builtins.toJSON decision})";

  inClaudeAllow = entry: builtins.elem (claudeBash entry.pattern) policy.claudePermissions.allow;
  inClaudeDeny = entry: builtins.elem (claudeBash entry.pattern) policy.claudePermissions.deny;
  inCodex = decision: entry: lib.hasInfix (codexRule decision entry.pattern) policy.codexRulesText;
  bashPrefixes = entries: builtins.filter (entry: entry.kind == "bash-prefix") entries;

  # One case per behavior that matters to an agent: destructive commands are
  # denied for both clients, safe read commands are allowed for both, and
  # client-only affordances stay with their client.
  cases = [
    {
      name = "sudo is denied";
      pattern = [ "sudo" ];
      claude = "deny";
      codex = "forbidden";
    }
    {
      name = "deploy commands are denied";
      pattern = [ "nix" "run" ".#deploy-forge01" ];
      claude = "deny";
      codex = "forbidden";
    }
    {
      name = "remote deploy shell is denied";
      pattern = [ "ssh" "deploy@forge01" ];
      claude = "deny";
      codex = "forbidden";
    }
    {
      name = "git status is allowed";
      pattern = [ "git" "status" ];
      claude = "allow";
      codex = "allow";
    }
    {
      name = "read-only codex exec is allowed";
      pattern = [ "codex" "exec" "--sandbox" "read-only" "--ephemeral" ];
      claude = "allow";
      codex = "allow";
    }
    {
      name = "sort is Codex-only";
      pattern = [ "sort" ];
      claude = null;
      codex = "allow";
    }
  ];
in
assert lib.assertMsg
  (lib.all
    (case:
      (case.claude == null || (case.claude == "allow" && inClaudeAllow case) || (case.claude == "deny" && inClaudeDeny case))
      && inCodex case.codex case)
    cases)
  "agents policy decision matrix failed: ${lib.concatStringsSep ", " (map (case: case.name) cases)}";
assert lib.assertMsg
  (lib.all (entry: inClaudeAllow entry && inCodex "allow" entry) (bashPrefixes policy.sharedPolicy.allow))
  "every shared allow prefix must reach both Claude and Codex";
assert lib.assertMsg
  (lib.all (entry: inClaudeDeny entry && inCodex "forbidden" entry) (bashPrefixes policy.sharedPolicy.deny))
  "every shared deny prefix must reach both Claude and Codex";
assert lib.assertMsg
  (builtins.elem "Read(.env)" policy.claudePermissions.deny
    && builtins.elem "Read(~/agents/**)" policy.claudePermissions.allow
    && builtins.elem "mcp__plugin_claude-code-home_Figma__get_code" policy.claudePermissions.allow)
  "Claude path and MCP permissions must render into the expected lists";
assert lib.assertMsg
  (inCodex "allow" { pattern = [ "sort" ]; } && !inClaudeAllow { pattern = [ "sort" ]; })
  "Codex-only allow rules must stay in the Codex rule text and out of Claude";
{
  policy-matrix = pkgs.runCommand "agents-policy-matrix" { } ''
    touch "$out"
  '';
}
