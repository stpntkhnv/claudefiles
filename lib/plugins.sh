_ensure_plugin() {
  local listing
  listing="$(cli_run 60 plugin list 2>/dev/null || true)"
  if _has_token "$1@$2" <<<"$listing"; then return 0; fi
  log "installing $1@$2"
  cli_run 300 plugin install "$1" --marketplace "$3" || warn "install '$1@$2' failed"
  return 0
}

plugins_apply() {
  local dotnet="${1:-false}" codex_plugin="${2:-false}"
  _ensure_plugin superpowers claude-plugins-official anthropics/claude-plugins-official
  if [ "$dotnet" = true ]; then
    command -v dotnet >/dev/null 2>&1 || warn "dotnet SDK not found; C# LSP will not start until installed"
    _ensure_plugin dotnet dotnet-agent-skills dotnet/skills
  fi
  if [ "$codex_plugin" = true ]; then
    command -v codex >/dev/null 2>&1 || warn "codex CLI not found; codex plugin will not function until installed"
    _ensure_plugin codex openai-codex openai/codex-plugin-cc
  fi
  return 0
}
