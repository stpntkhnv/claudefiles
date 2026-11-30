_RULES_LIB="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

_RULE_PERSONAL='Write short and direct. No emojis. No em-dashes. Avoid "ensure", "leverage",
"robust", "seamless", "utilize". Cite file:line when referencing code. No code comments unless asked.'

_RULE_CODEX_REVIEW='At superpowers checkpoints, run the `codex-review` skill for an independent Codex
cross-review, then triage its findings (superpowers:receiving-code-review) before showing the user:
- after writing a spec to docs/superpowers/specs/ (before the user-review gate),
- after writing a plan to docs/superpowers/plans/,
- at requesting-code-review, on the task diff.
Advisory and single-shot: Codex informs, it does not gate. If codex is unauthenticated, report and skip.'

rules_apply() {
  local name="$1" enabled="${2:-false}" text="${3:-}" dir f mark tmp
  dir="${CLAUDEFILES_TARGET:-$HOME/.claude}/rules"; f="$dir/$name.md"; mark="<!-- claudefiles-managed: $name -->"
  if [ -L "$f" ] || { [ -e "$f" ] && [ "$(head -n 1 "$f" 2>/dev/null)" != "$mark" ]; }; then
    warn "rules: $f is not claudefiles-managed; leaving it untouched"
    return 1
  fi
  if [ "$enabled" != true ]; then
    rm -f "$f"
    return 0
  fi
  mkdir -p "$dir"
  tmp="$(mktemp "$dir/.rules.XXXXXX")" || { warn "rules: cannot write $f"; return 1; }
  if ! printf '%s\n%s\n' "$mark" "$text" > "$tmp"; then rm -f "$tmp"; warn "rules: cannot write $f"; return 1; fi
  if cmp -s "$tmp" "$f"; then rm -f "$tmp"; return 0; fi
  chmod 644 "$tmp"
  mv -f "$tmp" "$f" || { rm -f "$tmp"; warn "rules: cannot write $f"; return 1; }
  return 0
}

claudemd_strip_legacy() {
  local f="${CLAUDEFILES_CLAUDE_MD:-${CLAUDEFILES_TARGET:-$HOME/.claude}/CLAUDE.md}"
  [ -e "$f" ] || return 0
  python3 "$_RULES_LIB/py/claudemd_strip.py" "$f" "$@" || warn "claudemd: cannot strip old blocks from $f"
  return 0
}

profile_rules() {
  local p="$1" strip="${2:-false}" name enabled text rc
  for name in personal codex-review; do
    enabled=false; text=""
    case "$p:$name" in
      vanilla:personal) enabled=true; text="$_RULE_PERSONAL" ;;
      super:codex-review) enabled="$(config_flag codex_review)"; text="$_RULE_CODEX_REVIEW" ;;
    esac
    rc=0; rules_apply "$name" "$enabled" "$text" || rc=$?
    if [ "$strip" = true ] && { [ "$rc" -eq 0 ] || [ "$enabled" != true ]; }; then claudemd_strip_legacy "$name"; fi
  done
  if [ "$strip" = true ]; then claudemd_strip_legacy vision; fi
  return 0
}
