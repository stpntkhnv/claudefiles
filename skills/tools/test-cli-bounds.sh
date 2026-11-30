#!/usr/bin/env bash
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"; cf="$(cd "$here/../.." && pwd)"
source "$cf/skills/tools/lib/faketools.bash"; setup_fixture_home >/dev/null; h="$HOME"
export CLAUDEFILES_CONTAINER=0
mkdir -p "$h/.config/claudefiles" "$h/main" "$h/system"
printf '{"flags":{"profile_super":true,"context7":true,"playwright":false,"azure_mcp":false,"ado":false,"dotnet_skills":false,"codex_review":false,"linear":false,"kb":false},"context7_api_key":""}' \
  > "$h/.config/claudefiles/secrets.json"
start=$(date +%s)
CLAUDE_FAKE_HANG=install CLAUDEFILES_CLI_TIMEOUT=2 CLAUDEFILES_ASSUME_TTY=0 bash "$cf/setup.sh" --non-interactive >"$h/out.log" 2>&1; rc=$?
[ $(( $(date +%s) - start )) -lt 120 ] || { echo "FAIL setup hung on a stalled install"; exit 1; }
[ "$rc" -ne 0 ] || { echo "FAIL super passed without superpowers"; exit 1; }
grep -q "profiles failed: super" "$h/out.log" || { echo "FAIL super not reported as failed"; cat "$h/out.log"; exit 1; }
rm -rf "$h/.claude" "$h/.claude-super"
CLAUDE_FAKE_VERSION=2.1.300 CLAUDEFILES_ASSUME_TTY=0 bash "$cf/setup.sh" --non-interactive >"$h/old.log" 2>&1 && { echo "FAIL old CLI accepted"; exit 1; }
grep -q "older than 2.1.329" "$h/old.log" || { echo "FAIL no floor message"; cat "$h/old.log"; exit 1; }
[ ! -e "$h/.claude/settings.json" ] && [ ! -e "$h/.claude-super" ] || { echo "FAIL old CLI run changed profiles"; exit 1; }
echo "PASS test-cli-bounds"
