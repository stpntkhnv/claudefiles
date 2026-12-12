_ORCH_MARKER="# claudefiles-orch"
_ORCH_SKILLS="orchestrator executor"

orch_enabled() {
  if [ "$(config_flag profile_super)" = true ] && [ "$(config_flag orchestration)" = true ]; then echo true; else echo false; fi
}

_orch_ours() {
  [ -f "$1" ] && [ ! -L "$1" ] && grep -qxF "$_ORCH_MARKER" "$1"
}

orch_apply() {
  local root="$1" enabled="$2" wrapper="$HOME/.local/bin/orch" runtime="$HOME/.local/share/claudefiles-runtime" foreign=false
  if { [ -e "$wrapper" ] || [ -L "$wrapper" ]; } && ! _orch_ours "$wrapper"; then
    warn "orch: $wrapper is not claudefiles-managed; leaving it untouched"
    foreign=true
  fi
  if [ "$enabled" != true ]; then
    [ "$foreign" = true ] || rm -f "$wrapper"
    rm -f "$runtime/orch-acceptance.md"
    if [ -d "$(profile_dir super)/skills" ]; then
      CLAUDEFILES_TARGET="$(profile_dir super)" orch_skills_apply "$root" false
    fi
    return 0
  fi
  mkdir -p "$HOME/.local/bin" "$runtime"
  cp "$root/claude/skills/executor/acceptance.md" "$runtime/orch-acceptance.md"
  [ "$foreign" = true ] && return 0
  printf '#!/usr/bin/env bash\n%s\nexec python3 "$HOME/.local/share/claudefiles-runtime/orch.py" "$@"\n' "$_ORCH_MARKER" > "$wrapper"
  chmod +x "$wrapper"
  log "orch → $wrapper"
}

orch_skills_apply() {
  local root="$1" enabled="$2" dst="${CLAUDEFILES_TARGET:-$HOME/.claude}/skills" s
  for s in $_ORCH_SKILLS; do
    if { [ -e "$dst/$s" ] || [ -L "$dst/$s" ]; } && { [ -L "$dst/$s" ] || [ ! -f "$dst/$s/.claudefiles" ]; }; then
      [ "$enabled" = true ] && warn "orch: $dst/$s is not claudefiles-managed; leaving it untouched"
      continue
    fi
    rm -rf "$dst/$s"
    if [ "$enabled" = true ]; then
      mkdir -p "$dst/$s"
      cp "$root/claude/skills/$s/"*.md "$dst/$s/"
      : > "$dst/$s/.claudefiles"
    fi
  done
}
