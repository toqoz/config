# Loads direnv in the shells coding agents start. They are not interactive, so
# direnv's own hook never runs in them. Claude Code runs this before every
# command (CLAUDE_ENV_FILE); for Codex in T3 Code, .zshenv sources it.
function _agent_direnv_export() {
  eval "$(direnv export zsh)"
}

autoload -Uz add-zsh-hook
add-zsh-hook chpwd _agent_direnv_export
_agent_direnv_export
