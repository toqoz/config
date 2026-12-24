{ config, lib, pkgs, ... }:
let
  tomlFormat = pkgs.formats.toml { };
  agentPolicy = import ../policy {
    inherit lib;
    inherit (config.home) homeDirectory;
  };

  managedSettings =
    {
      # GPT-6.2 Sol is the recommended everyday coding model; reach for
      # `-m gpt-6.3-astra` for demanding work. Its catalog default effort is
      # `low`, so raise the default and leave higher levels to per-task flags.
      model = "gpt-6.2-sol";
      model_reasoning_effort = "medium";

      # `/review` and `codex review` otherwise reuse the session model. The
      # automatic approval reviewer (`approvals_reviewer`) ignores this key.
      review_model = "gpt-6.3-astra";

      # Avoid Keychain prompts when T3 Code invokes Codex MCP servers.
      mcp_oauth_credentials_store = "file";

      # `features.multi_agent` is deprecated; `agents.enabled` is the current
      # switch and already defaults to true. Keep it explicit so the intent
      # survives the deprecation.
      agents.enabled = true;

      # Codex's "Approve for me" mode: escalated commands go to the
      # automatic reviewer (guardian) instead of prompting, inside the
      # workspace-write sandbox.
      approvals_reviewer = "auto_review";

      sandbox_workspace_write.network_access = true;

      hooks = lib.genAttrs [ "UserPromptSubmit" "PostModelRequest" "Stop" "PreToolUse" ] (
        event: [
          (lib.optionalAttrs (event == "PreToolUse") {
            matcher = "^(request_user_input|request_user_input_async)$";
          } // {
            hooks = [
              {
                type = "command";
                command = "${lib.escapeShellArg config.my.grokbotNotify.command} hook codex";
                timeout = 10;
              }
            ];
          })
        ]
      );

      notice.model_migrations = {
        "gpt-5.1-codex-mini" = "gpt-6.2-sol";
        "gpt-5.4" = "gpt-6.2-sol";
        # GPT-5.6 Sol and Terra left the model picker on 2026-12-02 and began
        # switching existing threads on 2026-12-23.
        "gpt-5.6-sol" = "gpt-6.2-sol";
        "gpt-5.6-terra" = "gpt-6.1-terra";
      };
    }
    // lib.optionalAttrs config.programs.mcp.enable {
      mcp_servers = lib.mapAttrs (
        name: server:
        lib.hm.mcp.transformMcpServer {
          inherit server;
          exclude = [
            "headers"
            "type"
          ];
          extraTransforms = [
            (s: s // lib.optionalAttrs (s.headers or { } != { }) { http_headers = s.headers; })
            lib.hm.mcp.addType
            (lib.hm.mcp.wrapEnvFilesCommand { inherit pkgs name; })
          ];
        }
      ) config.programs.mcp.servers;
    };

  managedConfig = tomlFormat.generate "codex-config-managed" managedSettings;
in
{
  programs.codex = {
    enable = true;
    package = null;

    context = ../AGENTS.md;

    rules = {
      default = agentPolicy.codexRulesText;
    };
  };

  home.file.".codex/config.managed.toml".source = managedConfig;

  home.activation.mergeCodexConfig = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    export PATH="${lib.makeBinPath [ pkgs.python3 ]}:$PATH"

    config_dir="$HOME/.codex"
    managed_config="$config_dir/config.managed.toml"
    live_config="$config_dir/config.toml"

    mkdir -p "$config_dir"
    umask 077
    tmp_config="$(mktemp "$config_dir/config.toml.XXXXXX")"
    trap 'rm -f "$tmp_config"' EXIT

    python3 - "$managed_config" "$live_config" "$tmp_config" <<'PY'
    import json
    import os
    import re
    import sys
    import tomllib

    managed_path, live_path, output_path = sys.argv[1:4]

    def load_live_config(path: str) -> dict:
        if not os.path.exists(path):
            return {}
        try:
            with open(path, "rb") as f:
                data = tomllib.load(f)
        except Exception:
            return {}
        return data

    _BARE_KEY_RE = re.compile(r"^[A-Za-z0-9_-]+$")

    def format_key(key: str) -> str:
        return key if _BARE_KEY_RE.match(key) else json.dumps(key)

    def format_value(value):
        if isinstance(value, bool):
            return "true" if value else "false"
        if isinstance(value, int):
            return str(value)
        if isinstance(value, float):
            return repr(value)
        if isinstance(value, str):
            return json.dumps(value)
        if isinstance(value, list):
            return "[" + ", ".join(format_value(item) for item in value) + "]"
        raise TypeError(f"unsupported TOML value: {value!r}")

    def emit_table(lines: list[str], path: list[str], table: dict) -> None:
        scalar_items = []
        child_tables = []
        for key, value in table.items():
            if isinstance(value, dict):
                child_tables.append((key, value))
            else:
                scalar_items.append((key, value))

        if path:
            if lines and lines[-1] != "":
                lines.append("")
            lines.append("[" + ".".join(format_key(part) for part in path) + "]")

        for key, value in scalar_items:
            lines.append(f"{format_key(key)} = {format_value(value)}")

        for key, value in child_tables:
            emit_table(lines, [*path, key], value)

    with open(managed_path, "r", encoding="utf-8") as f:
        managed_text = f.read().rstrip()

    lines = [managed_text] if managed_text else []
    live = load_live_config(live_path)
    projects = live.get("projects", {})
    if isinstance(projects, dict) and projects:
        emit_table(lines, ["projects"], projects)

    hooks = live.get("hooks", {})
    hook_state = hooks.get("state", {}) if isinstance(hooks, dict) else {}
    if isinstance(hook_state, dict) and hook_state:
        emit_table(lines, ["hooks", "state"], hook_state)

    rendered = "\n".join(lines).rstrip() + "\n"
    with open(output_path, "w", encoding="utf-8") as f:
        f.write(rendered)
    PY

    mv "$tmp_config" "$live_config"
    chmod 600 "$live_config"
    trap - EXIT
  '';
}
