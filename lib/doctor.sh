_DOCTOR_PY="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/py/doctor_checks.py"
_DOC_WARNS=0
_doc_ok()   { printf 'OK    %s\n' "$*"; }
_doc_warn() { printf 'WARN  %s\n' "$*"; _DOC_WARNS=$((_DOC_WARNS + 1)); }
_doc_info() { printf 'INFO  %s\n' "$*"; }

_doc_emit() {
  local prefix="$1" kind rest
  while read -r kind rest; do
    case "$kind" in
      OK) _doc_ok "$prefix$rest" ;;
      WARN) _doc_warn "$prefix$rest" ;;
      *) _doc_info "$prefix$rest" ;;
    esac
  done
}

_doctor_repo() {
  local root="$1" head applied remote state="${CLAUDEFILES_STATE_DIR:-$HOME/.config/claudefiles}"
  if ! head="$(git -C "$root" rev-parse HEAD 2>/dev/null)"; then _doc_warn "repo: $root is not a git checkout -- reclone it"; return 0; fi
  applied="$(cat "$state/last-applied-head" 2>/dev/null)"
  if [ "$applied" = "$head" ]; then _doc_ok "repo: setup.sh applied ${head:0:12}"
  else _doc_warn "repo: clone at ${head:0:12}, setup.sh last applied ${applied:-nothing} -- run $root/setup.sh"; fi
  remote="$(GIT_TERMINAL_PROMPT=0 GIT_SSH_COMMAND='ssh -o BatchMode=yes' timeout 10 git -C "$root" ls-remote origin refs/heads/main 2>/dev/null | cut -f1)"
  if [ -z "$remote" ]; then _doc_info "repo: origin not reachable, behind-origin check skipped"
  elif [ "$remote" = "$head" ] || git -C "$root" merge-base --is-ancestor "$remote" "$head" 2>/dev/null; then _doc_ok "repo: not behind origin/main"
  else _doc_warn "repo: origin/main is at ${remote:0:12} -- chezmoi update, or git -C $root pull --ff-only"; fi
}

_doctor_cli() {
  local v raw
  if [ ! -x "$(claude_bin)" ]; then _doc_warn "cli: claude not found -- install it"; return 0; fi
  if ! v="$(claude_version)"; then
    raw="$(cli_run 30 --version 2>/dev/null | head -n 1)"
    _doc_warn "cli: could not read the claude version${raw:+ ($raw)} -- check the claude install"
  elif claude_version_at_floor "$v"; then _doc_ok "cli: claude $v"
  else _doc_warn "cli: claude $v is older than 2.1.329 -- claude update"; fi
}

_doctor_dep() {
  local label="$1" fix="$2"; shift 2
  if "$@" >/dev/null 2>&1; then _doc_ok "deps: $label"; else _doc_warn "deps: $label missing -- $fix"; fi
}

_doctor_deps() {
  _doctor_dep "node and npx" "sudo pacman -S nodejs npm" _have_node_npx
  [ "$1" = true ] || return 0
  if [ "$(config_flag playwright)" = true ]; then _doctor_dep chromium "sudo pacman -S chromium" _chromium_present; fi
  if [ "$(config_flag dotnet_skills)" = true ]; then _doctor_dep "dotnet SDK" "sudo pacman -S dotnet-sdk" command -v dotnet; fi
  if [ "$(config_flag codex_review)" = true ]; then
    _doctor_dep "codex CLI >= 0.142.5" "npm install -g @openai/codex" _codex_ok
    _doctor_dep "codex login" "codex login" _codex_authed
  fi
  return 0
}

_doctor_launchers() {
  local rt="$HOME/.local/share/claudefiles-runtime" f
  for f in "$rt/bin/claude" "$HOME/.local/bin/claudefiles-kb"; do
    if [ -f "$f" ] && grep -q 'claudefiles-memory-' "$f"; then _doc_ok "launcher: $f"
    else _doc_warn "launcher: $f missing or not ours -- rerun setup.sh"; fi
  done
  if [ "$(command -v claude)" = "$rt/bin/claude" ]; then _doc_ok "launcher: claude on PATH is the memory launcher"
  else _doc_warn "launcher: claude on PATH is $(command -v claude || echo nothing) -- open a new shell, rerun setup.sh if it stays"; fi
}

_doctor_render() {
  local p="$1" root="$2" d tmp diffs="" r
  d="$(profile_dir "$p")"; tmp="$(mktemp -d)"
  if [ -f "$d/settings.json" ]; then cp "$d/settings.json" "$tmp/settings.json"; fi
  if [ -d "$d/rules" ]; then mkdir -p "$tmp/rules" && cp -rL "$d/rules/." "$tmp/rules/" 2>/dev/null; fi
  if ! ( export CLAUDEFILES_TARGET="$tmp" CLAUDE_CONFIG_DIR="$tmp"
         plugin_apply "$p" "$root" && profile_settings "$p" "$root" true && profile_rules "$p" ) >/dev/null 2>&1; then
    _doc_warn "$p: cannot render the expected files -- rerun setup.sh and read its warnings"; rm -rf "$tmp"; return 0
  fi
  python3 -c 'import json,sys
def load(p):
    try: return json.load(open(p))
    except FileNotFoundError: return None
sys.exit(0 if load(sys.argv[1]) == load(sys.argv[2]) else 1)' "$d/settings.json" "$tmp/settings.json" || diffs+=" settings.json"
  diff -r "$d/skills/claudefiles" "$tmp/skills/claudefiles" >/dev/null 2>&1 || diffs+=" skills/claudefiles"
  for r in personal codex-review; do
    if [ -e "$d/rules/$r.md" ] || [ -e "$tmp/rules/$r.md" ]; then cmp -s "$d/rules/$r.md" "$tmp/rules/$r.md" || diffs+=" rules/$r.md"; fi
  done
  rm -rf "$tmp"
  if [ -z "$diffs" ]; then _doc_ok "$p: files match the repo"; else _doc_warn "$p: a rerun would change$diffs -- rerun setup.sh"; fi
}

_doctor_profile() {
  local p="$1" root="$2" d w m r mj mode
  d="$(profile_dir "$p")"
  if [ ! -d "$d" ]; then _doc_warn "$p: $d missing -- rerun setup.sh"; return 0; fi
  w="$HOME/.local/bin/claude-$p"
  if [ -f "$w" ] && grep -qF "$_WRAPPER_MARKER" "$w"; then _doc_ok "$p: wrapper $w"; else _doc_warn "$p: wrapper $w missing or not ours -- rerun setup.sh"; fi
  if [ "$p" != vanilla ]; then
    if [ -e "$d/.credentials.json" ]; then _doc_ok "$p: credentials link"
    else _doc_warn "$p: $d/.credentials.json does not resolve -- log in with plain claude, then rerun setup.sh"; fi
  fi
  _doctor_render "$p" "$root"
  for r in personal codex-review; do
    if [ "$(_rule_enabled "$p" "$r")" = true ] && _rule_foreign "$d/rules/$r.md" "$r"; then
      _doc_warn "$p: rules/$r.md is not claudefiles-managed -- rename it so setup can write the rule"
    fi
  done
  mj="$d/skills/claudefiles/.mcp.json"
  if [ -f "$mj" ] && [ ! -L "$mj" ]; then
    mode="$(stat -c %a "$mj")"
    if [ "$mode" != 600 ]; then _doc_warn "$p: skills/claudefiles/.mcp.json has mode $mode, not 600 -- rerun setup.sh"; fi
  fi
  for m in "$(_mcp_manifest "$p")" "$( [ "$p" = vanilla ] && _mcp_legacy )"; do
    if [ -n "$m" ] && [ -f "$m" ]; then _doc_warn "$p: legacy $(basename "$m") still present -- migration pending, rerun setup.sh"; fi
  done
  if [ "$(config_flag kb)" = true ]; then
    if [ "$(head -n 1 "$d/rules/kb.md" 2>/dev/null)" = "$_KB_RULE_MARKER" ]; then _doc_ok "$p: kb rule"
    else _doc_warn "$p: rules/kb.md missing or not ours -- rerun setup.sh"; fi
  fi
  local out
  if out="$(CLAUDE_CONFIG_DIR="$d" cli_run 60 plugin list --json 2>/dev/null)"; then
    _doc_emit "$p: " < <(python3 "$_DOCTOR_PY" plugins "$d/settings.json" <<<"$out" || echo "WARN plugin check crashed -- run claude plugin list --json by hand")
  else
    _doc_warn "$p: claude plugin list failed or timed out -- run claude-$p plugin list"
  fi
  if out="$(CLAUDE_CONFIG_DIR="$d" cli_run 90 mcp list 2>/dev/null)"; then
    _doc_emit "$p: " < <(python3 "$_DOCTOR_PY" mcp "$d/skills/claudefiles/.mcp.json" "$p" <<<"$out" || echo "WARN mcp check crashed -- run claude mcp list by hand")
  else
    _doc_warn "$p: claude mcp list failed or timed out -- run claude-$p mcp list"
  fi
}

_doctor_orch() {
  local root="$1" rt="$HOME/.local/share/claudefiles-runtime" w="$HOME/.local/bin/orch" d s f
  if [ "$(orch_enabled)" != true ]; then
    if _orch_ours "$w"; then _doc_warn "orch: $w is installed but orchestration is off -- rerun setup.sh"; fi
    for s in $_ORCH_SKILLS; do
      if [ -f "$(profile_dir super)/skills/$s/.claudefiles" ]; then
        _doc_warn "orch: skill $s is installed but orchestration is off -- rerun setup.sh"
      fi
    done
    return 0
  fi
  if _orch_ours "$w"; then _doc_ok "orch: $w"; else _doc_warn "orch: $w missing or not ours -- rerun setup.sh"; fi
  for f in "$root"/lib/py/orch*.py; do
    cmp -s "$f" "$rt/$(basename "$f")" || _doc_warn "orch: $rt/$(basename "$f") differs from the repo -- rerun setup.sh"
  done
  cmp -s "$rt/orch-acceptance.md" "$root/claude/skills/executor/acceptance.md" \
    || _doc_warn "orch: $rt/orch-acceptance.md differs from the repo -- rerun setup.sh"
  d="$(profile_dir super)/skills"
  for s in $_ORCH_SKILLS; do
    if [ -f "$d/$s/.claudefiles" ] && diff -q -x .claudefiles "$d/$s" "$root/claude/skills/$s" >/dev/null 2>&1; then
      _doc_ok "orch: skill $s"
    else
      _doc_warn "orch: skill $s in $d missing or differs from the repo -- rerun setup.sh"
    fi
  done
}

doctor_run() {
  set +e
  local root="$1" super=false p
  _DOC_WARNS=0
  if [ "$(config_flag profile_super)" = true ]; then super=true; fi
  _doctor_repo "$root"
  _doctor_cli
  _doctor_deps "$super"
  _doctor_launchers
  _doctor_orch "$root"
  for p in vanilla super; do
    if [ "$p" = super ] && [ "$super" != true ]; then continue; fi
    _doctor_profile "$p" "$root"
  done
  if [ -d "$HOME/.claude-g" ]; then _doc_info "$HOME/.claude-g is no longer managed; delete it by hand when you no longer need its sessions"; fi
  if [ "$_DOC_WARNS" -eq 0 ]; then echo "doctor: all good"; return 0; fi
  echo "doctor: $_DOC_WARNS warning(s)"
  return 1
}
