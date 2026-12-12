#!/usr/bin/env bash
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"; cf="$(cd "$here/../.." && pwd)"
source "$cf/skills/tools/lib/faketools.bash"; setup_fixture_home >/dev/null; h="$HOME"
export CLAUDEFILES_CONTAINER=0
cfg="$h/.config/claudefiles"; mkdir -p "$cfg" "$h/.claude-super/skills/claudefiles"
cat > "$cfg/secrets.json" <<'JSON'
{ "flags":{"profile_super":true,"orchestration":false,"context7":true,"playwright":false,"azure_mcp":true,"ado":false,"dotnet_skills":false,"codex_review":false,"codex_plugin":false,"linear":false,"kb":false},
  "context7_api_key":"", "ado":{"email":"","orgs":[],"pat":{}} }
JSON
printf 'CREDS' > "$h/.claude/.credentials.json"
for n in context7 azure; do
  ( export CLAUDE_CONFIG_DIR="$h/.claude-super"; claude mcp add-json --scope user "$n" '{"type":"stdio","command":"x"}' )
done
printf '{"context7":{},"azure":{}}' > "$cfg/managed-mcp.super.json"
cat > "$h/.claude-super/settings.json" <<'JSON'
{ "hooks":{"SessionStart":[{"hooks":[{"type":"command","command":"/old/claude/hooks/detect-dotnet.sh"}]}],
           "Stop":[{"hooks":[{"type":"command","command":"paplay /old/claude/sounds/ready.wav >/dev/null 2>&1","async":true}]}]} }
JSON
printf 'mine' > "$h/.claude-super/skills/claudefiles/SKILL.md"
printf 'SEEDED' > "$cfg/last-applied-head"
out="$(CLAUDEFILES_ASSUME_TTY=0 bash "$cf/setup.sh" --non-interactive 2>&1)"; rc=$?
[ "$rc" -eq 1 ] || { echo "FAIL refused plugin exit $rc"; exit 1; }
printf '%s' "$out" | grep -q "profiles failed: super" || { echo "FAIL no failed-profile line"; exit 1; }
[ "$(fake_mcp_names "$h/.claude-super/.claude.json")" = "$(printf 'azure\ncontext7')" ] || { echo "FAIL registrations removed on a refused plugin"; exit 1; }
[ -f "$cfg/managed-mcp.super.json" ] || { echo "FAIL manifest deleted on a refused plugin"; exit 1; }
python3 -c 'import json,sys;h=json.load(open(sys.argv[1]))["hooks"];assert "SessionStart" in h and "Stop" in h,h' "$h/.claude-super/settings.json" \
  || { echo "FAIL legacy hooks stripped on a refused plugin"; exit 1; }
[ "$(cat "$cfg/last-applied-head")" = SEEDED ] || { echo "FAIL last-applied-head moved on failure"; exit 1; }
rm -rf "$h/.claude-super/skills/claudefiles"
CLAUDEFILES_ASSUME_TTY=0 bash "$cf/setup.sh" --non-interactive >/dev/null 2>&1 || { echo "FAIL second run failed"; exit 1; }
[ -z "$(fake_mcp_names "$h/.claude-super/.claude.json")" ] || { echo "FAIL registrations kept after the plugin was written"; exit 1; }
[ ! -e "$cfg/managed-mcp.super.json" ] || { echo "FAIL manifest kept after the plugin was written"; exit 1; }
python3 -c 'import json,sys;d=json.load(open(sys.argv[1]));assert "hooks" not in d,d' "$h/.claude-super/settings.json" \
  || { echo "FAIL legacy hooks kept after the plugin was written"; exit 1; }
python3 -c 'import json,sys;assert sorted(json.load(open(sys.argv[1]))["mcpServers"])==["azure","context7"]' "$h/.claude-super/skills/claudefiles/.mcp.json" \
  || { echo "FAIL plugin servers"; exit 1; }
[ "$(cat "$cfg/last-applied-head")" != SEEDED ] || { echo "FAIL last-applied-head not written"; exit 1; }
echo "PASS test-migration"
