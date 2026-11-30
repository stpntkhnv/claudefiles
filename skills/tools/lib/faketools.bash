# faketools.bash — test scaffolding: fixture HOME + a STATEFUL fake `claude` CLI.
# It logs every invocation (so tests can assert the commands setup.sh issues) AND
# remembers installed plugins / added marketplaces / added MCP servers, reflecting
# them back in `list` output — so a second setup run is a genuine no-op (finding 7).
#
# USAGE: call it DIRECTLY so its exports reach your shell, then read $HOME:
#     setup_fixture_home >/dev/null; h="$HOME"
# Do NOT write  h="$(setup_fixture_home)"  — command substitution runs it in a
# subshell, so the HOME/PATH/CLAUDE_FAKE_* exports never reach the caller and the
# functions under test would touch your REAL ~/.claude.
setup_fixture_home() {
  local h; h="$(mktemp -d)"
  mkdir -p "$h/.claude" "$h/.config"
  export HOME="$h"
  # The claudefiles wrapper exports CLAUDE_CONFIG_DIR, so the suite may be run from inside a
  # non-default profile. A fixture must never inherit it: modules under test would write to
  # the developer's real profile dir instead of the fixture.
  unset CLAUDE_CONFIG_DIR
  export CLAUDE_FAKE_LOG="$h/.claude-calls.log"; : > "$CLAUDE_FAKE_LOG"
  export CLAUDE_FAKE_STATE="$h/.claude-state"; mkdir -p "$CLAUDE_FAKE_STATE"
  local bin="$h/bin"; mkdir -p "$bin"
  local py; py="$(command -v python3)"
  export CLAUDE_FAKE_PY="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/fakeclaude.py"
  cat > "$bin/claude" <<EOF
#!/usr/bin/env bash
if [ "\$1 \$2" = "mcp login" ]; then
  echo "\$* CLAUDE_CONFIG_DIR=\${CLAUDE_CONFIG_DIR:-}" >> "\$CLAUDE_FAKE_LOG"
else
  echo "\$*" >> "\$CLAUDE_FAKE_LOG"
fi
if [ -n "\${CLAUDE_CONFIG_DIR:-}" ]; then
  store="\$CLAUDE_CONFIG_DIR/.claude.json"; conf="\$CLAUDE_CONFIG_DIR"; key="\$(printf '%s' "\$CLAUDE_CONFIG_DIR" | tr '/' '_')"
else
  store="\$HOME/.claude.json"; conf="\$HOME/.claude"; key=unset
fi
S="\$CLAUDE_FAKE_STATE/\$key"; mkdir -p "\$S"
exec "$py" "\$CLAUDE_FAKE_PY" "\$store" "\$conf" "\$S" "\$@"
EOF
  chmod +x "$bin/claude"
  printf '#!/usr/bin/env bash\necho "$*" >> "$HOME/.systemctl.log"\ncase "$*" in *is-active*) exit "${SYSTEMCTL_ACTIVE_RC:-3}" ;; esac\nexit 0\n' > "$bin/systemctl"
  printf '#!/usr/bin/env bash\necho yes\n' > "$bin/loginctl"
  chmod +x "$bin/systemctl" "$bin/loginctl"
  export PATH="$bin:$PATH"
  hash -r 2>/dev/null || true   # drop any cached real-claude path so the fake wins
  echo "$h"
}
fake_claude_calls() { echo "$CLAUDE_FAKE_LOG"; }
fake_state_dir() {
  local key=unset
  [ -n "${1:-}" ] && key="$(printf '%s' "$1" | tr '/' '_')"
  mkdir -p "$CLAUDE_FAKE_STATE/$key"; echo "$CLAUDE_FAKE_STATE/$key"
}
fake_mcp_names() {
  python3 -c 'import json,sys
try: d=json.load(open(sys.argv[1]))
except Exception: d={}
print("\n".join(sorted((d.get("mcpServers") or {}).keys())))' "$1"
}
