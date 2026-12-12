#!/usr/bin/env bash
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"; cf="$(cd "$here/../.." && pwd)"
source "$cf/skills/tools/lib/faketools.bash"; setup_fixture_home >/dev/null; h="$HOME"
for m in common config deps settings skills plugins mcp rules kb orch profiles clean; do source "$cf/lib/$m.sh"; done
export CLAUDEFILES_CONFIG_DIR="$h/.config/claudefiles"; mkdir -p "$CLAUDEFILES_CONFIG_DIR" "$h/.local/bin" "$h/.claude-g/projects"
printf '#!/usr/bin/env bash\n%s\nexec true\n' "$_WRAPPER_MARKER" > "$h/.local/bin/claude-g"
printf '{}' > "$CLAUDEFILES_CONFIG_DIR/managed-mcp.g.json"; printf '{}' > "$CLAUDEFILES_CONFIG_DIR/managed-kb.g.json"
printf 'keep' > "$h/.claude-g/projects/session"
out="$(retire_g 2>&1)"
[ ! -e "$h/.local/bin/claude-g" ] || { echo "FAIL marked wrapper kept"; exit 1; }
grep -q "can be deleted by hand" <<<"$out" || { echo "FAIL no retirement notice"; exit 1; }
[ ! -e "$CLAUDEFILES_CONFIG_DIR/managed-mcp.g.json" ] || { echo "FAIL g mcp manifest kept"; exit 1; }
[ ! -e "$CLAUDEFILES_CONFIG_DIR/managed-kb.g.json" ] || { echo "FAIL g kb manifest kept"; exit 1; }
[ "$(cat "$h/.claude-g/projects/session")" = keep ] || { echo "FAIL ~/.claude-g touched"; exit 1; }
out="$(retire_g 2>&1)"
grep -q "can be deleted by hand" <<<"$out" && { echo "FAIL notice repeated on a second run"; exit 1; }
printf '#!/usr/bin/env bash\nexec my-own-g\n' > "$h/.local/bin/claude-g"
retire_g >/dev/null 2>&1
[ -f "$h/.local/bin/claude-g" ] || { echo "FAIL foreign claude-g removed"; exit 1; }
ln -sf "$h/.local/bin/claude-g" "$h/.local/bin/claude-g-link"; rm -f "$h/.local/bin/claude-g"
printf '#!/usr/bin/env bash\n%s\n' "$_WRAPPER_MARKER" > "$h/target"; ln -s "$h/target" "$h/.local/bin/claude-g"
retire_g >/dev/null 2>&1
[ -L "$h/.local/bin/claude-g" ] || { echo "FAIL symlinked claude-g removed"; exit 1; }
echo "PASS test-retire-g"
