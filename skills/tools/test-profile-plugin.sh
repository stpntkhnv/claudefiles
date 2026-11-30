#!/usr/bin/env bash
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"; cf="$(cd "$here/../.." && pwd)"
source "$cf/skills/tools/lib/faketools.bash"; setup_fixture_home >/dev/null; h="$HOME"
py="$cf/lib/py/profile_plugin.py"; sec="$h/secrets.json"
printf '{"flags":{"context7":true,"playwright":false,"azure_mcp":true,"ado":false,"linear":true},"context7_api_key":"K"}' > "$sec"
d="$h/p/skills/claudefiles"
python3 "$py" "$sec" super "$cf" "$d" || { echo "FAIL render"; exit 1; }
python3 - "$d" "$cf" <<'PY' || { echo "FAIL content"; exit 1; }
import json, os, stat, sys
d, root = sys.argv[1], sys.argv[2]
assert json.load(open(f"{d}/.claude-plugin/plugin.json"))["name"] == "claudefiles"
h = json.load(open(f"{d}/hooks/hooks.json"))["hooks"]
assert h["SessionStart"][0]["hooks"][0]["command"] == f"{root}/claude/hooks/detect-dotnet.sh"
assert h["Stop"][0]["hooks"][0] == {"type": "command", "command": f"paplay {root}/claude/sounds/ready.wav >/dev/null 2>&1", "async": True}
assert h["Notification"] == h["Stop"]
assert stat.S_IMODE(os.stat(d).st_mode) == 0o700
assert stat.S_IMODE(os.stat(f"{d}/.mcp.json").st_mode) == 0o600
m = json.load(open(f"{d}/.mcp.json"))["mcpServers"]
assert sorted(m) == ["azure", "context7", "linear"], m
assert m["context7"]["args"][-2:] == ["--api-key", "K"], m["context7"]
PY
cp -a "$d" "$h/first"; python3 "$py" "$sec" super "$cf" "$d"
diff -r "$h/first" "$d" >/dev/null || { echo "FAIL rerun changed bytes"; exit 1; }
for s in . .claude-plugin hooks; do printf 'x' > "$d/$s/.tmp-abc"; done
ln -s "$h/first/.mcp.json" "$d/hooks/.tmp-link"; mkdir "$d/hooks/.tmp-dir"
python3 "$py" "$sec" super "$cf" "$d" || { echo "FAIL render with stray temp files"; exit 1; }
for s in . .claude-plugin hooks; do [ ! -e "$d/$s/.tmp-abc" ] || { echo "FAIL stray $s/.tmp-abc kept"; exit 1; }; done
[ -L "$d/hooks/.tmp-link" ] && [ -d "$d/hooks/.tmp-dir" ] || { echo "FAIL sweep removed a symlink or a directory"; exit 1; }
rm "$d/hooks/.tmp-link"; rmdir "$d/hooks/.tmp-dir"
diff -r "$h/first" "$d" >/dev/null || { echo "FAIL sweep changed rendered files"; exit 1; }
v="$h/v/skills/claudefiles"; python3 "$py" "$sec" vanilla "$cf" "$v"
python3 -c 'import json,sys;h=json.load(open(sys.argv[1]))["hooks"];assert "SessionStart" not in h and "Stop" in h' "$v/hooks/hooks.json" \
  || { echo "FAIL vanilla hooks"; exit 1; }
python3 -c 'import json,sys;m=json.load(open(sys.argv[1]))["mcpServers"];assert sorted(m)==["context7","linear"],m' "$v/.mcp.json" \
  || { echo "FAIL vanilla mcp"; exit 1; }
printf '{"flags":{"context7":true,"playwright":false,"azure_mcp":false,"ado":false,"linear":true},"context7_api_key":"K"}' > "$sec"
python3 "$py" "$sec" super "$cf" "$d" || { echo "FAIL rerender"; exit 1; }
python3 -c 'import json,sys;m=json.load(open(sys.argv[1]))["mcpServers"];assert sorted(m)==["context7","linear"],m' "$d/.mcp.json" \
  || { echo "FAIL azure not dropped"; exit 1; }
[ "$(stat -c %a "$d/.mcp.json")" = 600 ] || { echo "FAIL mcp mode after rerender"; exit 1; }
printf '{"flags":{"context7":true,"playwright":false,"azure_mcp":true,"ado":false,"linear":true},"context7_api_key":"K"}' > "$sec"
mkdir -p "$h/f/skills/claudefiles"; printf 'mine' > "$h/f/skills/claudefiles/SKILL.md"
python3 "$py" "$sec" super "$cf" "$h/f/skills/claudefiles" 2>/dev/null; [ $? -eq 3 ] || { echo "FAIL foreign dir not refused"; exit 1; }
[ ! -e "$h/f/skills/claudefiles/.claude-plugin" ] || { echo "FAIL wrote into a foreign dir"; exit 1; }
mkdir -p "$h/real"; ln -s "$h/real" "$h/l"; mkdir -p "$h/s/skills"; ln -s "$h/real" "$h/s/skills/claudefiles"
python3 "$py" "$sec" super "$cf" "$h/s/skills/claudefiles" 2>/dev/null; [ $? -eq 3 ] || { echo "FAIL symlinked dir not refused"; exit 1; }
[ -z "$(ls -A "$h/real")" ] || { echo "FAIL wrote through a symlink"; exit 1; }
python3 "$py" "$sec" super "$cf" "$h/t/skills/claudefiles"; rm "$h/t/skills/claudefiles/hooks/hooks.json"
ln -s "$h/real/x" "$h/t/skills/claudefiles/hooks/hooks.json"
python3 "$py" "$sec" super "$cf" "$h/t/skills/claudefiles" 2>/dev/null; [ $? -eq 3 ] || { echo "FAIL symlinked target not refused"; exit 1; }
mkdir -p "$h/i/skills/claudefiles/.claude-plugin"; cp "$d/.claude-plugin/plugin.json" "$h/i/skills/claudefiles/.claude-plugin/"
python3 "$py" "$sec" super "$cf" "$h/i/skills/claudefiles" || { echo "FAIL interrupted state not completed"; exit 1; }
[ -f "$h/i/skills/claudefiles/hooks/hooks.json" ] || { echo "FAIL interrupted state missing hooks"; exit 1; }
mkdir -p "$h/e/skills/claudefiles"; python3 "$py" "$sec" super "$cf" "$h/e/skills/claudefiles" || { echo "FAIL empty dir refused"; exit 1; }
python3 "$py" "$sec" super "$cf" "$h/r/skills/claudefiles"; rm "$h/r/skills/claudefiles/hooks/hooks.json"
ln -s "$h/real/y" "$h/r/skills/claudefiles/hooks/hooks.json"; printf '{"name":"claudefiles","x":1}\n' > "$h/r/skills/claudefiles/.claude-plugin/plugin.json"
snap() { (cd "$1" && find . -printf '%p %y %m %l\n' | sort; find . -type f -exec sha256sum {} + | sort); }
before="$(snap "$h/r")"; python3 "$py" "$sec" super "$cf" "$h/r/skills/claudefiles" 2>/dev/null
[ "$(snap "$h/r")" = "$before" ] || { echo "FAIL refusal changed files before refusing"; exit 1; }
mkdir -p "$h/sp ace"; cp -a "$cf/claude" "$h/sp ace/"; python3 "$py" "$sec" super "$h/sp ace" "$h/q/skills/claudefiles"
python3 -c 'import json,shlex,sys;c=json.load(open(sys.argv[1]))["hooks"]["Stop"][0]["hooks"][0]["command"];assert shlex.split(c)[1]==sys.argv[2]+"/claude/sounds/ready.wav",c' \
  "$h/q/skills/claudefiles/hooks/hooks.json" "$h/sp ace" || { echo "FAIL path with a space not quoted"; exit 1; }
mkdir -p "$h/j/skills/claudefiles/.claude-plugin"; printf '[]' > "$h/j/skills/claudefiles/.claude-plugin/plugin.json"
before="$(snap "$h/j")"; python3 "$py" "$sec" super "$cf" "$h/j/skills/claudefiles" 2>/dev/null; [ $? -eq 3 ] || { echo "FAIL non-object plugin.json not refused"; exit 1; }
[ "$(snap "$h/j")" = "$before" ] || { echo "FAIL non-object refusal changed files"; exit 1; }
echo "PASS test-profile-plugin"
