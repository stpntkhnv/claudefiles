#!/usr/bin/env bash
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"; cf="$(cd "$here/../.." && pwd)"
fails=0
chk()   { local d="$1"; shift; if "$@"; then printf 'ok   %s\n' "$d"; else printf 'FAIL %s\n' "$d"; fails=1; fi; }
hasln() { grep -qF -- "$1" "$2"; }
noln()  { ! grep -qF -- "$1" "$2"; }

source "$cf/skills/tools/lib/faketools.bash"
source "$cf/lib/common.sh"; source "$cf/lib/plugins.sh"

fresh() {
  setup_fixture_home >/dev/null; L="$(fake_claude_calls)"
  export CLAUDE_CONFIG_DIR="$HOME/.claude-super"; mkdir -p "$CLAUDE_CONFIG_DIR"
  ST="$(fake_state_dir "$CLAUDE_CONFIG_DIR")"
}

fresh
plugins_apply false false
chk "sp: installed with marketplace" hasln "plugin install superpowers --marketplace anthropics/claude-plugins-official" "$L"
chk "sp: no marketplace add"         noln  "plugin marketplace add" "$L"
chk "dotnet off: no dotnet install"  noln  "plugin install dotnet" "$L"
chk "codex off: no codex install"    noln  "plugin install codex" "$L"

fresh
plugins_apply true false
chk "dotnet on: dotnet installed" hasln "plugin install dotnet --marketplace dotnet/skills" "$L"

fresh
plugins_apply false true
chk "codex on: codex installed" hasln "plugin install codex --marketplace openai/codex-plugin-cc" "$L"

: > "$CLAUDE_FAKE_LOG"
plugins_apply false true
chk "rerun: no plugin install" noln "plugin install" "$L"

fresh
printf '%s\n' "superpowers@claude-plugins-official" > "$ST/plugins"
plugins_apply false false
chk "installed: no install call" noln "plugin install" "$L"

fresh
printf '%s\n' "superpowers@claude-plugins-official-x" > "$ST/plugins"
plugins_apply false false
chk "collision: superpowers still installed" hasln "plugin install superpowers" "$L"

fresh
h2="$HOME/failbin"; mkdir -p "$h2"
cat > "$h2/claude" <<'EOT'
#!/usr/bin/env bash
case "$1 $2" in
  "plugin install") exit 1 ;;
  *) exit 0 ;;
esac
EOT
chmod +x "$h2/claude"; export PATH="$h2:$PATH"; hash -r 2>/dev/null || true
out="$( set -e; plugins_apply false 2>&1 )"; rc=$?
chk "failing install: returns 0 under set -e" [ "$rc" -eq 0 ]
chk "failing install: warns"                  grep -q "install 'superpowers@claude-plugins-official' failed" <<<"$out"

[ "$fails" -eq 0 ] && echo "PASS test-plugins" || { echo "SOME test-plugins CASES FAILED"; exit 1; }
