#!/usr/bin/env bash
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"; cf="$(cd "$here/../.." && pwd)"
source "$cf/skills/tools/lib/faketools.bash"; setup_fixture_home >/dev/null; h="$HOME"
for m in common config deps settings skills plugins mcp rules kb orch profiles clean; do source "$cf/lib/$m.sh"; done
export CLAUDEFILES_CONFIG_DIR="$h/.config/claudefiles"; mkdir -p "$CLAUDEFILES_CONFIG_DIR"
reg() { ( if [ "$1" = unset ]; then unset CLAUDE_CONFIG_DIR; else export CLAUDE_CONFIG_DIR="$1"; fi; claude mcp add-json --scope user "$2" '{"type":"stdio","command":"x"}' ); }
reg unset context7; reg "$h/.claude" context7; reg "$h/.claude" mine; reg "$h/.claude-super" context7; reg "$h/.claude-super" azure
printf '{"context7":{}}' > "$CLAUDEFILES_CONFIG_DIR/managed-mcp.vanilla.json"
printf '{"context7":{}}' > "$CLAUDEFILES_CONFIG_DIR/managed-mcp.json"
printf '{"context7":{},"azure":{}}' > "$CLAUDEFILES_CONFIG_DIR/managed-mcp.super.json"
( export CLAUDE_CONFIG_DIR="$h/.claude-super"; mcp_migrate_legacy super ) >/dev/null 2>&1
[ -z "$(fake_mcp_names "$h/.claude-super/.claude.json")" ] || { echo "FAIL super servers left"; exit 1; }
[ ! -e "$CLAUDEFILES_CONFIG_DIR/managed-mcp.super.json" ] || { echo "FAIL super manifest kept"; exit 1; }
[ "$(fake_mcp_names "$h/.claude/.claude.json")" = "$(printf 'context7\nmine')" ] || { echo "FAIL super touched vanilla"; exit 1; }
[ "$(fake_mcp_names "$h/.claude.json")" = context7 ] || { echo "FAIL super touched ~/.claude.json"; exit 1; }
( export CLAUDE_CONFIG_DIR="$h/.claude"; mcp_migrate_legacy vanilla ) >/dev/null 2>&1
[ "$(fake_mcp_names "$h/.claude/.claude.json")" = mine ] || { echo "FAIL vanilla store wrong"; exit 1; }
[ -z "$(fake_mcp_names "$h/.claude.json")" ] || { echo "FAIL ~/.claude.json not cleaned"; exit 1; }
[ ! -e "$CLAUDEFILES_CONFIG_DIR/managed-mcp.vanilla.json" ] && [ ! -e "$CLAUDEFILES_CONFIG_DIR/managed-mcp.json" ] || { echo "FAIL vanilla manifests kept"; exit 1; }
: > "$CLAUDE_FAKE_LOG"; ( export CLAUDE_CONFIG_DIR="$h/.claude"; mcp_migrate_legacy vanilla ) >/dev/null 2>&1
[ -s "$CLAUDE_FAKE_LOG" ] && { echo "FAIL second run called the CLI"; exit 1; }
printf 'not json' > "$CLAUDEFILES_CONFIG_DIR/managed-mcp.super.json"
( export CLAUDE_CONFIG_DIR="$h/.claude-super"; mcp_migrate_legacy super ) >/dev/null 2>&1
[ -e "$CLAUDEFILES_CONFIG_DIR/managed-mcp.super.json" ] || { echo "FAIL unreadable manifest deleted"; exit 1; }
rm -f "$CLAUDEFILES_CONFIG_DIR/managed-mcp.super.json"
reg "$h/.claude-super" stuck; printf '{"stuck":{}}' > "$CLAUDEFILES_CONFIG_DIR/managed-mcp.super.json"
cat > "$h/bin/claude-wrap" <<'EOF'
#!/usr/bin/env bash
case "$*" in *"mcp remove"*) exit 0 ;; esac
exec "$REAL_FAKE" "$@"
EOF
chmod +x "$h/bin/claude-wrap"
( export CLAUDE_CONFIG_DIR="$h/.claude-super" REAL_FAKE="$h/bin/claude"; claude_bin() { echo "$h/bin/claude-wrap"; }; mcp_migrate_legacy super ) >/dev/null 2>&1
[ -e "$CLAUDEFILES_CONFIG_DIR/managed-mcp.super.json" ] || { echo "FAIL manifest deleted while a name remained"; exit 1; }
( export CLAUDE_CONFIG_DIR="$h/.claude-super"; mcp_migrate_legacy super ) >/dev/null 2>&1
[ ! -e "$CLAUDEFILES_CONFIG_DIR/managed-mcp.super.json" ] || { echo "FAIL manifest kept after a real removal"; exit 1; }
cp "$h/.claude-super/.claude.json" "$h/store.bak"
printf '{"mcpServers": ' > "$h/.claude-super/.claude.json"
printf '{"azure":{}}' > "$CLAUDEFILES_CONFIG_DIR/managed-mcp.super.json"
( export CLAUDE_CONFIG_DIR="$h/.claude-super"; mcp_migrate_legacy super ) >/dev/null 2>&1
[ -e "$CLAUDEFILES_CONFIG_DIR/managed-mcp.super.json" ] || { echo "FAIL manifest deleted with an unreadable store"; exit 1; }
for bad in '[]' 'null'; do
  printf '%s' "$bad" > "$h/.claude-super/.claude.json"
  printf '{"azure":{}}' > "$CLAUDEFILES_CONFIG_DIR/managed-mcp.super.json"
  ( export CLAUDE_CONFIG_DIR="$h/.claude-super"; mcp_migrate_legacy super ) >/dev/null 2>&1
  [ -e "$CLAUDEFILES_CONFIG_DIR/managed-mcp.super.json" ] || { echo "FAIL manifest deleted with a store holding $bad"; exit 1; }
done
cp "$h/store.bak" "$h/.claude-super/.claude.json"; rm -f "$CLAUDEFILES_CONFIG_DIR/managed-mcp.super.json"
python3 "$cf/lib/py/mcp_legacy.py" names "$h/store.bak" >/dev/null || { echo "FAIL names on an object"; exit 1; }
python3 "$cf/lib/py/mcp_legacy.py" names "$h/nope.json" 2>/dev/null; [ $? -eq 2 ] || { echo "FAIL names on a missing file"; exit 1; }
printf '[]' > "$h/arr.json"; python3 "$cf/lib/py/mcp_legacy.py" names "$h/arr.json"; [ $? -eq 2 ] || { echo "FAIL names on an array"; exit 1; }
[ -z "$(python3 "$cf/lib/py/mcp_legacy.py" present "$h/nope.json" a)" ] || { echo "FAIL present on a missing store"; exit 1; }
printf '{"mcpServers":[]}' > "$h/bad.json"; python3 "$cf/lib/py/mcp_legacy.py" present "$h/bad.json" a; [ $? -eq 2 ] || { echo "FAIL present on a bad mcpServers"; exit 1; }
printf '{"mcpServers":{"b":{},"a":{}}}' > "$h/two.json"
[ "$(python3 "$cf/lib/py/mcp_legacy.py" present "$h/two.json" a x b)" = "$(printf 'a\nb')" ] || { echo "FAIL present order"; exit 1; }
printf '{"flags":{"linear":true}}' > "$CLAUDEFILES_CONFIG_DIR/secrets.json"
mkdir -p "$h/.claude/skills/claudefiles/.claude-plugin"
printf '{"name":"claudefiles"}' > "$h/.claude/skills/claudefiles/.claude-plugin/plugin.json"
printf '{"mcpServers":{"linear":{"type":"http","url":"https://mcp.linear.app/mcp"}}}' > "$h/.claude/skills/claudefiles/.mcp.json"
: > "$CLAUDE_FAKE_LOG"
CLAUDEFILES_ASSUME_TTY=1 mcp_linear_login vanilla >/dev/null 2>&1
grep -q "mcp get plugin:claudefiles:linear" "$CLAUDE_FAKE_LOG" || { echo "FAIL linear status by old name"; exit 1; }
grep -q "mcp login plugin:claudefiles:linear CLAUDE_CONFIG_DIR=" "$CLAUDE_FAKE_LOG" || { echo "FAIL linear login by old name"; exit 1; }
cat > "$h/bin/claude-stdin" <<'EOF'
#!/usr/bin/env bash
case "$1 $2" in
  "mcp login") line=""; read -r line || true; echo "login-stdin=$line" >> "$CLAUDE_FAKE_LOG" ;;
  "mcp get") line=""; read -r line || true; echo "get-stdin=$line" >> "$CLAUDE_FAKE_LOG" ;;
esac
exec "$REAL_FAKE" "$@"
EOF
chmod +x "$h/bin/claude-stdin"
: > "$CLAUDE_FAKE_LOG"
printf 'x\n' | ( export REAL_FAKE="$h/bin/claude"; claude_bin() { echo "$h/bin/claude-stdin"; }; CLAUDEFILES_ASSUME_TTY=1 mcp_linear_login vanilla ) >/dev/null 2>&1
grep -qx "login-stdin=x" "$CLAUDE_FAKE_LOG" || { echo "FAIL linear login did not get the caller's stdin"; cat "$CLAUDE_FAKE_LOG"; exit 1; }
grep -qx "get-stdin=" "$CLAUDE_FAKE_LOG" || { echo "FAIL linear status check read the caller's stdin"; cat "$CLAUDE_FAKE_LOG"; exit 1; }

printf '%s' '{"flags":{"linear":false}}' > "$h/.config/claudefiles/secrets.json"
: > "$CLAUDE_FAKE_LOG"
CLAUDEFILES_ASSUME_TTY=1 mcp_linear_login vanilla
grep -q "mcp " "$CLAUDE_FAKE_LOG" && { echo FAIL login-touched-cli-with-flag-off; exit 1; }
printf '%s' '{"flags":{"linear":true}}' > "$h/.config/claudefiles/secrets.json"

: > "$CLAUDE_FAKE_LOG"
CLAUDE_FAKE_MCP_AUTH=ok CLAUDEFILES_ASSUME_TTY=1 mcp_linear_login vanilla
grep -q "mcp login" "$CLAUDE_FAKE_LOG" && { echo FAIL login-when-already-authed; exit 1; }

: > "$CLAUDE_FAKE_LOG"
CLAUDE_FAKE_MCP_AUTH=unknown CLAUDEFILES_ASSUME_TTY=1 mcp_linear_login vanilla 2> "$h/linear-unknown.log"
grep -q "mcp login" "$CLAUDE_FAKE_LOG" && { echo FAIL login-on-unknown-status; exit 1; }
grep -q "unexpected status" "$h/linear-unknown.log" || { echo FAIL no-warn-on-unknown-status; exit 1; }

: > "$CLAUDE_FAKE_LOG"
CLAUDEFILES_ASSUME_TTY=0 mcp_linear_login vanilla 2> "$h/linear-notty.log"
grep -q "mcp login" "$CLAUDE_FAKE_LOG" && { echo FAIL login-without-tty; exit 1; }
grep -q "claude mcp login plugin:claudefiles:linear" "$h/linear-notty.log" || { echo FAIL no-manual-hint-without-tty; exit 1; }

: > "$CLAUDE_FAKE_LOG"
( claude_bin() { echo "$h/no-such-claude"; }; mcp_linear_login vanilla ) 2> "$h/linear-nocli.log" \
  || { echo FAIL login-nonzero-without-cli; exit 1; }
grep -q "claude not available" "$h/linear-nocli.log" || { echo FAIL no-warn-without-cli; exit 1; }
[ -s "$CLAUDE_FAKE_LOG" ] && { echo FAIL cli-called-when-unavailable; exit 1; }

tdir="$(mktemp -d)"
cat > "$tdir/timeout" <<'EOF'
#!/usr/bin/env bash
exit 124
EOF
chmod +x "$tdir/timeout"
: > "$CLAUDE_FAKE_LOG"
( export PATH="$tdir:$PATH"; CLAUDEFILES_ASSUME_TTY=1 mcp_linear_login vanilla ) 2> "$h/linear-timeout.log" \
  || { echo FAIL login-nonzero-on-check-timeout; exit 1; }
grep -q "status check timed out" "$h/linear-timeout.log" || { echo FAIL no-timeout-message; exit 1; }
grep -q "not in this profile's config" "$h/linear-timeout.log" && { echo FAIL timeout-used-drift-message; exit 1; }
grep -q "mcp login" "$CLAUDE_FAKE_LOG" && { echo FAIL login-attempted-after-timeout; exit 1; }
rm -rf "$tdir"
echo "ok linear-login-timeout-branch"

rm -rf "$h/.claude/skills/claudefiles"
: > "$CLAUDE_FAKE_LOG"
CLAUDEFILES_ASSUME_TTY=1 mcp_linear_login vanilla 2> "$h/linear-missing.log" \
  || { echo FAIL login-nonzero-on-missing-server; exit 1; }
grep -q "mcp login" "$CLAUDE_FAKE_LOG" && { echo FAIL login-on-missing-server; exit 1; }
grep -q "not in this profile's config" "$h/linear-missing.log" || { echo FAIL no-warn-on-missing-server; exit 1; }
echo "ok linear-login-gate"

# --- Finding-1 regression: the CLI calls in mcp_linear_login must run in the terminal's foreground
# process group (see the --foreground comment in lib/mcp.sh). faketools.bash's fake `claude` is a
# plain bash script that never touches a terminal, so it cannot see GNU timeout backgrounding the
# wrapped command (setpgid(0,0) without --foreground) — that blind spot is exactly how the bug
# shipped. This needs a real pty (via `script`) and a stub that reports what it actually got,
# deterministically — no reliance on the real CLI's tcsetattr actually hanging the process.
if ! command -v script >/dev/null 2>&1; then
  echo "SKIP foreground-regression: 'script' (util-linux) not available on this machine"
else
  fgdir="$(mktemp -d)"
  cat > "$fgdir/claude" <<'EOF'
#!/usr/bin/env bash
# Purpose-built stub for the finding-1 regression test only (not faketools.bash's fake): `mcp get`
# just needs to trigger the needs-auth branch; `mcp login` reports its own process group against
# the terminal's foreground process group, instead of actually blocking on tty access.
case "$1 $2" in
  "mcp get")
    printf 'plugin:claudefiles:linear:\n  Status: ! Needs authentication\n'; exit 0 ;;
  "mcp login")
    pgid="$(ps -o pgid= -p $$ | tr -d ' ')"; tpgid="$(ps -o tpgid= -p $$ | tr -d ' ')"
    [ "$pgid" = "$tpgid" ] && echo FOREGROUND || echo BACKGROUND
    exit 0 ;;
  *) exit 0 ;;
esac
EOF
  chmod +x "$fgdir/claude"
  runner="$fgdir/run.sh"
  cat > "$runner" <<EOF
#!/usr/bin/env bash
set -euo pipefail
source "$cf/lib/common.sh"; source "$cf/lib/config.sh"; source "$cf/lib/mcp.sh"
export CLAUDEFILES_ASSUME_TTY=1
mcp_linear_login vanilla
EOF
  printf '%s' '{"flags":{"linear":true}}' > "$h/.config/claudefiles/secrets.json"
  # Bounded by an outer (test-harness-only, not code-under-test) timeout: a real regression here
  # is the CLI getting stopped, not just slow, so a future break should fail fast, not wedge the
  # whole suite. The stub above cannot itself hang -- it only reports pgid vs tpgid and exits.
  # tr strips the \r a pty adds (termios ONLCR turns the stub's LF into CRLF) so the exact-line
  # match below isn't fooled by a trailing \r.
  fgout="$(PATH="$fgdir:$PATH" timeout 15 script -qec "bash '$runner'" /dev/null | tr -d '\r')"
  echo "$fgout" | grep -q "^FOREGROUND$" || { echo "FAIL foreground-regression: expected FOREGROUND, got: $fgout"; exit 1; }
  echo "$fgout" | grep -q "^BACKGROUND$" && { echo "FAIL foreground-regression: got BACKGROUND"; exit 1; }
  rm -rf "$fgdir"
  echo "ok foreground-regression"
fi

echo "PASS test-mcp"
