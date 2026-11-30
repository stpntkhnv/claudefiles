#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"; cf="$(cd "$here/../.." && pwd)"
source "$cf/skills/tools/lib/faketools.bash"; setup_fixture_home >/dev/null; h="$HOME"
source "$cf/lib/common.sh"; source "$cf/lib/settings.sh"
SUPER="$cf/claude/settings/settings.super.template.json"
VANILLA="$cf/claude/settings/settings.vanilla.template.json"

# --- super profile: full stack, hook path rendered, unknown key preserved ---
cat > "$h/.claude/settings.json" <<'EOF'
{ "myCustomKey": {"keep":"me"} }
EOF
settings_apply "$SUPER" true true
python3 - "$h/.claude/settings.json" "$cf" <<'PY'
import json,sys; d=json.load(open(sys.argv[1])); cf=sys.argv[2]
assert d["myCustomKey"]=={"keep":"me"}, "unknown key not preserved"
assert d["model"]=="opus[1m]" and d["theme"]=="auto" and d["tui"]=="fullscreen"
assert d["editorMode"]=="vim", "super editorMode not applied"
assert d["statusLine"]["command"]==f"{cf}/claude/statusline/statusline.sh super", "super statusline arg not rendered"
assert "hooks" not in d, "settings carry hooks"
assert d["enabledPlugins"].get("dotnet@dotnet-agent-skills") is True
assert d["enabledPlugins"].get("codex@openai-codex") is True
print("ok super")
PY

# --- super with dotnet+codex off: plugins+marketplaces gated out ---
settings_apply "$SUPER" false false
python3 - "$h/.claude/settings.json" <<'PY'
import json,sys; d=json.load(open(sys.argv[1]))
assert "dotnet@dotnet-agent-skills" not in d["enabledPlugins"]
assert "codex@openai-codex" not in d["enabledPlugins"]
assert "dotnet-agent-skills" not in d["extraKnownMarketplaces"]
assert d["enabledPlugins"]["superpowers@claude-plugins-official"] is True
print("ok super gated")
PY

# --- MIGRATION: existing super dir -> vanilla strips machinery AND model/effort ---
cat > "$h/.claude/settings.json" <<'EOF'
{ "model":"opus[1m]", "effortLevel":"xhigh", "tui":"fullscreen", "theme":"dark",
  "enabledPlugins":{"superpowers@claude-plugins-official":true,"dotnet@dotnet-agent-skills":true},
  "hooks":{"SessionStart":[{"hooks":[{"type":"command","command":"/old/detect.sh"}]}]},
  "myCustomKey":{"keep":"me"} }
EOF
settings_apply "$VANILLA" false false
python3 - "$h/.claude/settings.json" "$cf" <<'PY'
import json,sys; d=json.load(open(sys.argv[1])); cf=sys.argv[2]
assert d["theme"]=="auto", "vanilla theme not applied"
assert d["editorMode"]=="vim", "vanilla editorMode not applied"
assert d["statusLine"]["command"]==f"{cf}/claude/statusline/statusline.sh vanilla", "vanilla statusline arg not rendered"
assert "enabledPlugins" not in d, "super plugins not removed"
assert d["hooks"]["SessionStart"][0]["hooks"][0]["command"] == "/old/detect.sh", "foreign hook lost"
assert "model" not in d and "effortLevel" not in d, "heavy defaults not reset on migration"
assert d["myCustomKey"]=={"keep":"me"}, "unknown key lost"
print("ok migration")
PY

# --- STEADY STATE: user re-adds model on a non-super vanilla dir; re-apply keeps it ---
python3 - "$h/.claude/settings.json" <<'PY'
import json,sys; d=json.load(open(sys.argv[1])); d["model"]="sonnet"; d["effortLevel"]="medium"
json.dump(d, open(sys.argv[1],"w"), indent=2)
PY
settings_apply "$VANILLA" false false
python3 - "$h/.claude/settings.json" <<'PY'
import json,sys; d=json.load(open(sys.argv[1]))
assert d["model"]=="sonnet" and d["effortLevel"]=="medium", "user model/effort clobbered on steady-state run"
print("ok steady-state preserves user model/effort")
PY

# --- target-awareness: writes to CLAUDEFILES_TARGET, not $HOME/.claude ---
alt="$h/.claude-super"; mkdir -p "$alt"
CLAUDEFILES_TARGET="$alt" settings_apply "$SUPER" false false
[ -f "$alt/settings.json" ] || { echo FAIL target-not-written; exit 1; }

LEG_HOOK='/r/claude/hooks/detect-dotnet.sh'; LEG_SOUND='paplay /r/claude/sounds/ready.wav >/dev/null 2>&1'
jm() { python3 "$cf/lib/py/jsonmerge.py" "$VANILLA" "$1" false false "${2:-false}"; }
same() { python3 -c 'import json,sys;assert json.load(open(sys.argv[1]))["hooks"]==json.load(open(sys.argv[2]))["hooks"]' "$1" "$2"; }
cat > "$h/legacy.json" <<EOF
{ "hooks": {
  "SessionStart": [ { "hooks": [ { "type": "command", "command": "$LEG_HOOK" } ] } ],
  "Stop": [ { "hooks": [ { "type": "command", "command": "$LEG_SOUND", "async": true } ] },
            { "matcher": "x", "hooks": [ { "type": "command", "command": "notify-send hi" } ] },
            { "matcher": "m", "hooks": [ { "type": "command", "command": "$LEG_SOUND" }, { "type": "command", "command": "echo mine" } ] } ],
  "Notification": [ { "hooks": [ { "type": "command", "command": "$LEG_SOUND", "async": true } ] } ] } }
EOF
cp "$h/legacy.json" "$h/strip.json"; jm "$h/strip.json" true
python3 - "$h/strip.json" <<'PY'
import json,sys; d=json.load(open(sys.argv[1]))["hooks"]
assert set(d)=={"Stop"}, d
assert len(d["Stop"])==2, d
assert d["Stop"][0]=={"matcher":"x","hooks":[{"type":"command","command":"notify-send hi"}]}, d
assert d["Stop"][1]=={"matcher":"m","hooks":[{"type":"command","command":"echo mine"}]}, d
PY
cat > "$h/last.json" <<EOF
{ "hooks": { "Stop": [ { "hooks": [ { "type": "command", "command": "$LEG_SOUND" } ] } ] }, "k": 1 }
EOF
jm "$h/last.json" true
python3 -c 'import json,sys;d=json.load(open(sys.argv[1]));assert "hooks" not in d and d["k"]==1,d' "$h/last.json" || { echo "FAIL emptied hooks key kept"; exit 1; }
cat > "$h/lookalike.json" <<'EOF'
{ "hooks": { "Stop": [ { "hooks": [ { "type": "command", "command": "paplay /x/claude/sounds/ready.wav >/dev/null 2>&1; echo done" } ] } ] } }
EOF
cp "$h/lookalike.json" "$h/lookalike.before"; jm "$h/lookalike.json" true
same "$h/lookalike.json" "$h/lookalike.before" || { echo "FAIL lookalike hook stripped"; exit 1; }
printf '{ "hooks": { "SessionStart": [ { "hooks": [ { "type": "command", "command": "/x/claude/hooks/detect-dotnet.sh\\n" } ] } ] } }' > "$h/nl.json"
cp "$h/nl.json" "$h/nl.before"; jm "$h/nl.json" true
same "$h/nl.json" "$h/nl.before" || { echo "FAIL trailing-newline hook stripped"; exit 1; }
cp "$h/legacy.json" "$h/keep.json"; jm "$h/keep.json" false
same "$h/keep.json" "$h/legacy.json" || { echo "FAIL hooks changed without the flag"; exit 1; }
cat > "$h/foreign.json" <<'EOF'
{ "hooks": { "Stop": [ { "hooks": [ { "type": "command", "command": "notify-send hi" } ] } ] } }
EOF
cp "$h/foreign.json" "$h/foreign.before"; jm "$h/foreign.json" true; jm "$h/foreign.json" true
same "$h/foreign.json" "$h/foreign.before" || { echo "FAIL foreign hooks lost"; exit 1; }
mkdir -p "$h/corrupt-dir"; printf '{' > "$h/corrupt-dir/settings.json"
if CLAUDEFILES_TARGET="$h/corrupt-dir" settings_apply "$VANILLA" false false 2>/dev/null; then echo "FAIL corrupt settings not a failure"; exit 1; fi

echo "PASS test-settings"
