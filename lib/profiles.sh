# profiles.sh — profile recipes + per-profile wiring. Source after the other lib/*.sh modules.
profile_dir() { # <name>
  case "$1" in vanilla) echo "$HOME/.claude" ;; *) echo "$HOME/.claude-$1" ;; esac
}

plugin_apply() { # <profile> <repo_root>
  local p="$1" root="$2" dir="${CLAUDEFILES_TARGET:-$HOME/.claude}/skills/claudefiles"
  if ! python3 "$root/lib/py/profile_plugin.py" "$(config_path)" "$p" "$root" "$dir"; then
    warn "$p: generated plugin not written at $dir"
    return 1
  fi
  log "plugin → $dir"
}

profile_settings() { # <profile> <repo_root> <strip_legacy_hooks>
  local p="$1" root="$2" strip="$3" dotnet=false cpe=false
  if [ "$p" = super ]; then
    dotnet="$(config_flag dotnet_skills)"
    if [ "$(config_flag codex_review)" = true ] && [ "$(config_flag codex_plugin)" = true ]; then cpe=true; fi
  fi
  settings_apply "$root/claude/settings/settings.$p.template.json" "$dotnet" "$cpe" "$strip"
}

recipe_vanilla() { # <repo_root>  (caller exports CLAUDEFILES_TARGET + CLAUDE_CONFIG_DIR)
  local root="$1" plugin_ok=true settings_ok=true
  plugin_apply vanilla "$root" || plugin_ok=false
  profile_settings vanilla "$root" "$plugin_ok" || settings_ok=false
  skills_apply "$root" false false "$(config_flag kb)"
  claudemd_apply false               # drop codex nudge if migrating off super
  claudemd_personal_apply true
  kb_apply vanilla "$(config_flag kb)"
  local servers; servers="$(python3 "$root/claude/mcp/build_servers.py" "$(config_path)" vanilla)"
  mcp_apply "$servers" "$(_mcp_manifest vanilla)" "$(_mcp_legacy)"
  if [ "$plugin_ok" != true ] || [ "$settings_ok" != true ]; then return 1; fi
}

recipe_super() { # <repo_root>
  local root="$1" dotnet cr cpe plugin_ok=true settings_ok=true
  dotnet="$(config_flag dotnet_skills)"; cr="$(config_flag codex_review)"
  cpe=false; [ "$cr" = true ] && [ "$(config_flag codex_plugin)" = true ] && cpe=true
  plugins_apply "$dotnet" "$cpe" || warn "super: plugins_apply reported an error (continuing to verify)"
  plugin_apply super "$root" || plugin_ok=false
  profile_settings super "$root" "$plugin_ok" || settings_ok=false
  skills_apply "$root" "$dotnet" "$cr" "$(config_flag kb)"
  claudemd_apply "$cr"
  claudemd_personal_apply false      # keep super's CLAUDE.md as before (personal block is vanilla-only)
  claudemd_vision_apply off
  kb_apply super "$(config_flag kb)"
  local servers; servers="$(python3 "$root/claude/mcp/build_servers.py" "$(config_path)")"
  mcp_apply "$servers" "$(_mcp_manifest super)"
  # P1a: super counts as successful ONLY if its core plugin is actually installed. plugins_apply
  # swallows install errors internally, so verify against reality. CLAUDE_CONFIG_DIR is already
  # exported to the super dir by the caller, so this checks the right profile.
  if [ -x "$(claude_bin)" ]; then
    cli_run 60 plugin list 2>/dev/null | grep -q 'superpowers@' \
      || { warn "super: superpowers plugin missing after install — marking profile failed"; return 1; }
  else
    warn "super: claude not on PATH; cannot verify superpowers install"
  fi
  if [ "$plugin_ok" != true ] || [ "$settings_ok" != true ]; then return 1; fi
}

ensure_credentials_symlink() { # <target_dir>
  local dir="$1" src="$HOME/.claude/.credentials.json"
  [ "$dir" = "$HOME/.claude" ] && return 0            # default dir owns the real file
  if [ -e "$dir/.credentials.json" ] || [ -L "$dir/.credentials.json" ]; then
    return 0                                           # idempotent; -L covers a dangling link
  fi
  mkdir -p "$dir"; ln -s "$src" "$dir/.credentials.json"
  log "linked credentials → $dir/.credentials.json"
}

_dir_on_path() { case ":$PATH:" in *":$1:"*) return 0 ;; *) return 1 ;; esac; }

_WRAPPER_MARKER="# claudefiles-managed-wrapper"
generate_wrapper() { # <name> <target_dir>
  local name="$1" dir="$2" bin="$HOME/.local/bin" w
  mkdir -p "$bin"; w="$bin/claude-$name"
  if [ -e "$w" ] && ! grep -qF "$_WRAPPER_MARKER" "$w" 2>/dev/null; then
    warn "$w exists and is not claudefiles-managed; leaving it untouched (P2b)"; return 0
  fi
  local runtime="$HOME/.local/share/claudefiles-runtime/repo_memory.py"
  printf '#!/usr/bin/env bash\n%s\nexec env CLAUDE_CONFIG_DIR=%q python3 %q launch "$@"\n' "$_WRAPPER_MARKER" "$dir" "$runtime" > "$w"
  chmod +x "$w"
  log "wrapper → $w"
  # The installer activates PATH in new shells. Offer an immediate fix for this shell too,
  # including a container HOME whose PATH still points at the host's .local/bin.
  _dir_on_path "$bin" || warn "$bin is not on \$PATH in this shell. After setup, open a new terminal; for immediate use: export PATH=\"\$HOME/.local/bin:\$PATH\""
}

retire_g() {
  local w="$HOME/.local/bin/claude-g"
  if [ -f "$w" ] && [ ! -L "$w" ] && grep -qF "$_WRAPPER_MARKER" "$w" 2>/dev/null; then
    rm -f "$w"
    log "profile g retired: removed $w; $HOME/.claude-g is no longer managed and can be deleted by hand"
  fi
  rm -f "$CLAUDEFILES_CONFIG_DIR/managed-mcp.g.json" "$CLAUDEFILES_CONFIG_DIR/managed-kb.g.json"
  return 0
}

provision_selected() { # <repo_root> <profile...>; sets PROVISION_FAILED=(); runs each recipe in a subshell
  local root="$1"; shift
  kb_launchers_apply "$root"
  PROVISION_FAILED=()
  if [ "${CLAUDEFILES_CLEAN_ACTIVE:-false}" = true ]; then
    log "clean install: wiping $*"     # phase B: the profile list is finally resolved here
  fi
  local p dir
  for p in "$@"; do
    dir="$(profile_dir "$p")"
    log "profile: $p → $dir"
    if ( export CLAUDEFILES_TARGET="$dir"; export CLAUDE_CONFIG_DIR="$dir"
         if [ "${CLAUDEFILES_CLEAN_ACTIVE:-false}" = true ]; then clean_profile "$p" || exit 1; fi
         "recipe_$p" "$root" ); then
      ensure_credentials_symlink "$dir"
      generate_wrapper "$p" "$dir"
    else
      warn "profile '$p' failed to provision"; PROVISION_FAILED+=("$p")
    fi
  done
}
