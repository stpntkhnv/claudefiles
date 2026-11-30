# settings.sh — own the managed keys of a profile's settings.json, preserve the rest.
_SET_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
settings_apply() { # settings_apply <template_path> <dotnet> <codex_plugin> [<strip_legacy_hooks>]
  local tmpl="$1" dotnet="${2:-false}" codex_plugin="${3:-false}"
  local target="${CLAUDEFILES_TARGET:-$HOME/.claude}/settings.json"
  local repo; repo="$(cd "$_SET_DIR/.." && pwd)"
  local statusline="$repo/claude/statusline/statusline.sh"
  local rendered; rendered="$(mktemp)"
  sed -e "s#<STATUSLINE_PATH>#$statusline#g" "$tmpl" > "$rendered"
  if ! python3 "$_SET_DIR/py/jsonmerge.py" "$rendered" "$target" "$dotnet" "$codex_plugin" "${4:-false}"; then
    rm -f "$rendered"
    return 1
  fi
  rm -f "$rendered"
  log "settings.json applied → $target (dotnet: $dotnet, codex_plugin: $codex_plugin)"
}
