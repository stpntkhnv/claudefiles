# mcp.sh — removes MCP registrations an older setup.sh recorded in manifests; Linear login.
_mcp_manifest() { echo "${CLAUDEFILES_CONFIG_DIR:-$HOME/.config/claudefiles}/managed-mcp.$1.json"; }
_mcp_legacy()   { echo "${CLAUDEFILES_CONFIG_DIR:-$HOME/.config/claudefiles}/managed-mcp.json"; }

_MCP_PY="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/py/mcp_legacy.py"

_mcp_remove_in() {
  local store="$1" dir="$2" name="$3"
  if [ "$store" = "$HOME/.claude.json" ]; then
    ( unset CLAUDE_CONFIG_DIR; cli_run 30 mcp remove --scope user "$name" >/dev/null 2>&1 ) || true
  else
    ( export CLAUDE_CONFIG_DIR="$dir"; cli_run 30 mcp remove --scope user "$name" >/dev/null 2>&1 ) || true
  fi
}

mcp_migrate_legacy() {
  local p="$1" dir m names store name left
  dir="$(profile_dir "$p")"
  local manifests=("$(_mcp_manifest "$p")") stores=("$dir/.claude.json")
  if [ "$p" = vanilla ]; then manifests+=("$(_mcp_legacy)"); stores+=("$HOME/.claude.json"); fi
  for m in "${manifests[@]}"; do
    [ -f "$m" ] || continue
    if ! names="$(python3 "$_MCP_PY" names "$m")"; then warn "mcp: cannot read $m; kept for the next run"; continue; fi
    if [ ! -x "$(claude_bin)" ]; then warn "mcp: claude not available; $m kept for the next run"; continue; fi
    local unreadable=false found
    for store in "${stores[@]}"; do
      if ! found="$(python3 "$_MCP_PY" present "$store" $names)"; then unreadable=true; continue; fi
      for name in $found; do _mcp_remove_in "$store" "$dir" "$name"; done
    done
    left=""
    for store in "${stores[@]}"; do
      if ! found="$(python3 "$_MCP_PY" present "$store" $names)"; then unreadable=true; continue; fi
      left+="$found "
    done
    if [ "$unreadable" = true ]; then warn "mcp: a config store could not be read; $m kept for the next run"; continue; fi
    if [ -n "${left//[[:space:]]/}" ]; then warn "mcp: still registered after removal: $left-- $m kept for the next run"; continue; fi
    rm -f "$m"
    log "mcp: removed the servers $(basename "$m") recorded"
  done
  return 0
}

# Linear is the only managed server that needs an interactive OAuth login: add-json puts it in the
# config, `claude mcp login` makes it usable. The browser is opened only on a POSITIVE signal, but
# no branch here is silent: an unknown status (wording changed, server failed) warns instead of
# returning quietly, or a future CLI rename would switch the login off unnoticed. A non-zero
# `mcp get` (that isn't a timeout, see below) means the server is missing from this profile while
# its manifest still lists it, so mcp_apply took the unchanged early-return (mcp.sh:9-13) — report
# the drift, don't paper over it.
# Never fatal: setup.sh runs under set -e and a browser flow must not fail a profile.
mcp_linear_login() { # mcp_linear_login <profile>
  local profile="$1" cb status rc=0 fix="run: claude mcp login plugin:claudefiles:linear"
  [ "$(config_flag linear)" = true ] || return 0
  cb="$(claude_bin)"
  if [ ! -x "$cb" ] && ! command -v "$cb" >/dev/null 2>&1; then
    warn "linear ($profile): claude not available — $fix"; return 0
  fi
  # --foreground on both calls below: GNU timeout otherwise calls setpgid(0,0) and runs the CLI in
  # a NEW, background process group relative to the controlling terminal. The Claude CLI does
  # tcsetattr on startup regardless of subcommand; from a background group that raises SIGTTOU (or
  # SIGTTIN on read) and the process just STOPS — not exits — so timeout's own signal never lands
  # (a stopped process doesn't act on a pending TERM), and the call hangs well past its bound. This
  # is the entire reason the phase works at all when run from an interactive ./setup.sh; it looks
  # removable because the fake `claude` in tests never touches the terminal and never shows it.
  # Not adding -k: --foreground already means timeout can't kill(2) the whole group on expiry, only
  # the direct child pid — -k would only re-signal that same pid and doesn't restore group-kill, so
  # it wouldn't close that gap, and neither call here is known to spawn grandchildren that outlive
  # a plain SIGTERM (login's browser is launched by the OS opener, not left as our child).
  status="$(cli_run 30 mcp get plugin:claudefiles:linear 2>&1)" || rc=$?
  if [ "$rc" -eq 124 ]; then
    warn "linear ($profile): status check timed out — $fix"; return 0
  elif [ "$rc" -ne 0 ]; then
    warn "linear ($profile): not in this profile's config -- rerun ./setup.sh, then $fix"
    return 0
  fi
  case "$status" in
    *"Needs authentication"*)
      if _has_tty; then
        log "linear ($profile): opening browser to authenticate"
        cli_run 300 mcp login plugin:claudefiles:linear || warn "linear ($profile): login failed — $fix"
      else
        warn "linear ($profile): not authenticated — $fix"
      fi ;;
    *Connected*) : ;;
    *) warn "linear ($profile): unexpected status from 'claude mcp get plugin:claudefiles:linear' — $fix" ;;
  esac
  return 0
}
