#!/usr/bin/env bash
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"; cf="$(cd "$here/../.." && pwd)"
source "$cf/skills/tools/lib/faketools.bash"; setup_fixture_home >/dev/null; h="$HOME"
export CLAUDEFILES_CONTAINER=0 CLAUDE_FAKE_MCP_AUTH=ok
mkdir -p "$h/.config/claudefiles" "$h/main" "$h/system"
printf '{"flags":{"profile_super":true,"orchestration":false,"context7":true,"playwright":false,"azure_mcp":false,"ado":false,"dotnet_skills":false,"codex_review":false,"linear":false,"kb":false},"context7_api_key":""}' \
  > "$h/.config/claudefiles/secrets.json"
for b in node npx; do printf '#!/usr/bin/env bash\nexit 0\n' > "$h/bin/$b"; chmod +x "$h/bin/$b"; done
printf '{}' > "$h/.claude/.credentials.json"
CLAUDEFILES_ASSUME_TTY=0 bash "$cf/setup.sh" --non-interactive >/dev/null 2>&1 || { echo "FAIL setup"; exit 1; }
export PATH="$h/.local/share/claudefiles-runtime/bin:$PATH"; hash -r
snap() { (cd "$h" && find .claude .claude-super .config/claudefiles .local/bin -type f -exec sha256sum {} + 2>/dev/null | sort); }
before="$(snap)"
doc() { bash "$cf/setup.sh" --doctor > "$h/doc.log" 2>&1; }
doc; rc=$?
[ "$rc" -eq 0 ] || { echo "FAIL healthy state not clean"; cat "$h/doc.log"; exit 1; }
grep -q '^INFO  repo: origin not reachable' "$h/doc.log" || grep -q '^OK    repo: not behind' "$h/doc.log" || { echo "FAIL no origin line"; cat "$h/doc.log"; exit 1; }
[ "$(snap)" = "$before" ] || { echo "FAIL doctor changed files"; exit 1; }
expect() { doc; [ $? -eq 1 ] && grep -q "$1" "$h/doc.log" || { echo "FAIL expected WARN: $1"; cat "$h/doc.log"; exit 1; }; }
python3 -c 'import json,sys;p=sys.argv[1];d=json.load(open(p));d["theme"]="dark";json.dump(d,open(p,"w"))' "$h/.claude/settings.json"
expect "^WARN  vanilla: a rerun would change settings.json"
CLAUDEFILES_ASSUME_TTY=0 bash "$cf/setup.sh" --non-interactive >/dev/null 2>&1
printf 'x' >> "$h/.claude-super/skills/claudefiles/hooks/hooks.json"; expect "^WARN  super: a rerun would change skills/claudefiles"
CLAUDEFILES_ASSUME_TTY=0 bash "$cf/setup.sh" --non-interactive >/dev/null 2>&1
printf '{}' > "$h/.config/claudefiles/managed-mcp.super.json"; expect "^WARN  super: legacy managed-mcp.super.json"
rm -f "$h/.config/claudefiles/managed-mcp.super.json"
: > "$(fake_state_dir "$h/.claude-super")/plugins"; expect "^WARN  super: plugin superpowers@claude-plugins-official"
CLAUDEFILES_ASSUME_TTY=0 bash "$cf/setup.sh" --non-interactive >/dev/null 2>&1
CLAUDE_FAKE_MCP_AUTH=needs expect "^WARN  vanilla: plugin:claudefiles:context7 needs authentication"
printf 'deadbeef' > "$h/.config/claudefiles/last-applied-head"; expect "^WARN  repo: clone at"
CLAUDEFILES_ASSUME_TTY=0 bash "$cf/setup.sh" --non-interactive >/dev/null 2>&1
mv "$h/.claude/.credentials.json" "$h/creds.bak"; expect "^WARN  super: .*credentials.json does not resolve"; mv "$h/creds.bak" "$h/.claude/.credentials.json"
mkdir -p "$h/elsewhere-rules"; printf 'x' > "$h/elsewhere-rules/keep.md"; mv "$h/.claude/rules" "$h/rules.bak"; ln -s "$h/elsewhere-rules" "$h/.claude/rules"
bash "$cf/setup.sh" --doctor >/dev/null 2>&1; [ "$(ls "$h/elsewhere-rules")" = keep.md ] || { echo "FAIL doctor wrote through a symlinked rules dir"; exit 1; }
rm "$h/.claude/rules"; mv "$h/rules.bak" "$h/.claude/rules"
chmod 644 "$h/.claude/skills/claudefiles/.mcp.json"; expect "^WARN  vanilla: skills/claudefiles/.mcp.json has mode 644, not 600 -- rerun setup.sh"
CLAUDEFILES_ASSUME_TTY=0 bash "$cf/setup.sh" --non-interactive >/dev/null 2>&1
printf 'mine\n' > "$h/.claude/rules/personal.md"; expect "^WARN  vanilla: rules/personal.md is not claudefiles-managed -- rename it so setup can write the rule"
rm "$h/.claude/rules/personal.md"; ln -s "$h/elsewhere-rules/keep.md" "$h/.claude/rules/personal.md"; expect "^WARN  vanilla: rules/personal.md is not claudefiles-managed"
rm "$h/.claude/rules/personal.md"; CLAUDEFILES_ASSUME_TTY=0 bash "$cf/setup.sh" --non-interactive >/dev/null 2>&1
mkdir -p "$h/.claude-super/rules"; printf 'mine\n' > "$h/.claude-super/rules/personal.md"
doc; rc=$?; [ "$rc" -eq 0 ] && ! grep -q "rules/personal.md" "$h/doc.log" || { echo "FAIL disabled foreign rule reported"; cat "$h/doc.log"; exit 1; }
rm "$h/.claude-super/rules/personal.md"
printf 'x' > "$h/.claude-super/skills/claudefiles/hooks/.tmp-abc"; expect "^WARN  super: a rerun would change skills/claudefiles"
CLAUDEFILES_ASSUME_TTY=0 bash "$cf/setup.sh" --non-interactive >/dev/null 2>&1
[ ! -e "$h/.claude-super/skills/claudefiles/hooks/.tmp-abc" ] || { echo "FAIL stray temp file kept by a render"; exit 1; }
doc || { echo "FAIL doctor still reports a difference after the render"; cat "$h/doc.log"; exit 1; }
mv "$h/bin/claude" "$h/bin/claude-real"
printf '#!/usr/bin/env bash\ncase "$*" in *"mcp list"*) exit 1 ;; esac\nexec "%s" "$@"\n' "$h/bin/claude-real" > "$h/bin/claude"; chmod +x "$h/bin/claude"; hash -r
expect "^WARN  vanilla: claude mcp list failed"
CLAUDE_FAKE_VERSION=2.1.300 expect "^WARN  cli: claude 2.1.300 is older than 2.1.329 -- claude update"
printf '#!/usr/bin/env bash\nif [ "$1" = --version ]; then echo "2.1.329 (Claude Code)"; exit 124; fi\nexec "%s" "$@"\n' "$h/bin/claude-real" > "$h/bin/claude"; hash -r
expect "^WARN  cli: could not read the claude version (2.1.329 (Claude Code)) -- check the claude install"
echo "PASS test-doctor"
