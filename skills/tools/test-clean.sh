#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"; cf="$(cd "$here/../.." && pwd)"
# root ignores file modes, which would silently defeat the fail-closed and chmod assertions below
[ "$(id -u)" -eq 0 ] && { echo "SKIP test-clean (running as root)"; exit 0; }
source "$cf/skills/tools/lib/faketools.bash"; setup_fixture_home >/dev/null; h="$HOME"
for m in common config deps settings skills mcp claudemd plugins kb profiles clean; do source "$cf/lib/$m.sh"; done
export CLAUDEFILES_CONFIG_DIR="$h/.config/claudefiles"; mkdir -p "$CLAUDEFILES_CONFIG_DIR"
export CLAUDEFILES_CLEAN_SKIP_NET=1

# --- clean_wanted: the gate. Nothing here may delete anything.
# no TTY, no force -> plain update (silent, no die)
if CLAUDEFILES_ASSUME_TTY=0 clean_wanted >/dev/null 2>&1; then echo "FAIL no-tty-wanted"; exit 1; fi
# no TTY + force -> die: wiping every answer with no way to re-enter them bricks the machine
if (CLAUDEFILES_ASSUME_TTY=0 CLAUDEFILES_CLEAN=1 clean_wanted) >/dev/null 2>&1; then
  echo "FAIL force-no-tty-should-die"; exit 1; fi
# TTY, declined
if printf 'n\n' | CLAUDEFILES_ASSUME_TTY=1 clean_wanted >/dev/null 2>&1; then echo "FAIL declined-still-wanted"; exit 1; fi
# TTY, y but the confirmation word is wrong -> declined
if printf 'y\nyes\n' | CLAUDEFILES_ASSUME_TTY=1 clean_wanted >/dev/null 2>&1; then echo "FAIL wrong-word-accepted"; exit 1; fi
# TTY, y + the word
printf 'y\nclean\n' | CLAUDEFILES_ASSUME_TTY=1 clean_wanted >/dev/null 2>&1 || { echo "FAIL confirmed-not-wanted"; exit 1; }
# force answers the y/N question only; the word is still required
printf 'clean\n' | CLAUDEFILES_ASSUME_TTY=1 CLAUDEFILES_CLEAN=1 clean_wanted >/dev/null 2>&1 || { echo "FAIL force-not-wanted"; exit 1; }
# the announcement names what survives, so the user can judge the blast radius. The "removed"
# assertion must be reachable ONLY through _CLEAN_PATHS: 'settings.json' and '.credentials.json'
# are both hardcoded elsewhere in _clean_paths_announce's own format strings (settings.json.bak* in
# one, the `kept:` line in the other), so asserting them passes even with _CLEAN_PATHS=(). Both
# 'output-styles' and 'plugins' are in the array and appear nowhere else in the announcement.
out="$(printf 'y\nclean\n' | CLAUDEFILES_ASSUME_TTY=1 clean_wanted 2>&1)"
printf '%s' "$out" | grep -qF '.credentials.json' || { echo "FAIL announce-missing-kept"; exit 1; }
printf '%s' "$out" | grep -qF 'output-styles'     || { echo "FAIL announce-missing-array-output-styles"; exit 1; }
printf '%s' "$out" | grep -qF 'plugins'           || { echo "FAIL announce-missing-array-plugins"; exit 1; }

# --- clean_preflight: hard gates, because a clean profile is rebuilt from the network
if (PATH="$h/empty-bin" clean_preflight) >/dev/null 2>&1; then echo "FAIL preflight-without-claude"; exit 1; fi
mkdir -p "$h/netbin"; printf '#!/usr/bin/env bash\nexit 1\n' > "$h/netbin/git"; chmod +x "$h/netbin/git"
if (PATH="$h/netbin:$PATH" CLAUDEFILES_CLEAN_SKIP_NET=0 clean_preflight) >/dev/null 2>&1; then
  echo "FAIL preflight-ignores-unreachable-github"; exit 1; fi
clean_preflight >/dev/null 2>&1 || { echo "FAIL preflight-rejects-good-env"; exit 1; }

# --- backup + global wipe
printf '{"flags":{"context7":true}}' > "$CLAUDEFILES_CONFIG_DIR/secrets.json"; chmod 600 "$CLAUDEFILES_CONFIG_DIR/secrets.json"
printf '{"context7":{}}' > "$CLAUDEFILES_CONFIG_DIR/managed-mcp.vanilla.json"
printf '{"context7":{}}' > "$CLAUDEFILES_CONFIG_DIR/managed-mcp.json"
clean_backup_open 20260728-000000 >/dev/null
b="$CLAUDEFILES_CLEAN_BACKUP"
[ -d "$b" ] || { echo "FAIL backup-dir-missing"; exit 1; }
[ "$(stat -c %a "$b")" = 700 ] || { echo "FAIL backup-dir-mode"; exit 1; }
clean_global >/dev/null
[ -e "$CLAUDEFILES_CONFIG_DIR/secrets.json" ] && { echo "FAIL secrets-survived"; exit 1; }
[ -e "$CLAUDEFILES_CONFIG_DIR/managed-mcp.vanilla.json" ] && { echo "FAIL manifest-survived"; exit 1; }
[ -e "$CLAUDEFILES_CONFIG_DIR/managed-mcp.json" ] && { echo "FAIL legacy-manifest-survived"; exit 1; }
[ -f "$b/global/secrets.json" ] || { echo "FAIL secrets-not-backed-up"; exit 1; }
[ "$(stat -c %a "$b/global/secrets.json")" = 600 ] || { echo "FAIL backup-secrets-mode"; exit 1; }
[ -f "$b/global/managed-mcp.vanilla.json" ] || { echo "FAIL manifest-not-backed-up"; exit 1; }

# fail-closed: a backup that cannot be written must abort BEFORE anything is deleted.
# The DESTINATION dir is what must be unwritable — chmod-ing the backup root would not do it,
# since global/ already exists and mkdir -p plus a write inside it would both still succeed.
printf '{"flags":{}}' > "$CLAUDEFILES_CONFIG_DIR/secrets.json"
chmod 500 "$b/global"
if (clean_global) >/dev/null 2>&1; then chmod 700 "$b/global"; echo "FAIL backup-not-fail-closed"; exit 1; fi
chmod 700 "$b/global"
[ -f "$CLAUDEFILES_CONFIG_DIR/secrets.json" ] || { echo "FAIL deleted-despite-backup-failure"; exit 1; }

# taking a missing source is a no-op, not a failure: absent files are the normal case
clean_backup_take "$CLAUDEFILES_CONFIG_DIR/nope.json" "global/nope.json" || { echo "FAIL take-missing-src"; exit 1; }
[ -e "$b/global/nope.json" ] && { echo "FAIL invented-backup"; exit 1; }

# --- clean_profile: the demolition itself
d="$h/.claude"
mkdir -p "$d/skills/ges-esp" "$d/skills/context7-mcp" "$d/skills/leftover/foo" \
         "$d/rules" "$d/agents" "$d/plugins/repos" "$d/projects/x" "$d/sessions"
printf 'STRAY' > "$d/skills/ges-esp/SKILL.md"
printf 'LEFT' > "$d/skills/leftover/foo/SKILL.md"
printf '{"a":1}' > "$d/settings.json"
printf 'LOCAL' > "$d/settings.local.json"
printf 'BAK' > "$d/settings.json.bak.20260101-000000"
printf 'hand-written' > "$d/CLAUDE.md"
printf 'RULE' > "$d/rules/context7.md"
printf 'PLUG' > "$d/plugins/config.json"
printf 'CREDS' > "$d/.credentials.json"
printf 'HIST' > "$d/history.jsonl"
python3 -c 'import json,sys;json.dump({"mcpServers":{"context7":{},"stray":{}},"oauthAccount":{"e":"x"}},open(sys.argv[1],"w"))' "$d/.claude.json"
# legacy ~/.claude.json: pre-CLAUDE_CONFIG_DIR layout, still carries mcpServers for the default profile
python3 -c 'import json,sys;json.dump({"mcpServers":{"old":{}},"oauthAccount":{"e":"x"},"projects":{"p":1}},open(sys.argv[1],"w"))' "$h/.claude.json"
chmod 600 "$h/.claude.json"

: > "$CLAUDE_FAKE_LOG"
( export CLAUDEFILES_TARGET="$d" CLAUDE_CONFIG_DIR="$d"; clean_profile vanilla ) >/dev/null \
  || { echo "FAIL clean_profile-vanilla-failed"; exit 1; }

for gone in settings.json settings.local.json settings.json.bak.20260101-000000 CLAUDE.md \
            skills plugins rules agents; do
  [ -e "$d/$gone" ] && { echo "FAIL survived: $gone"; exit 1; }
done
for kept in .credentials.json history.jsonl projects/x sessions .claude.json; do
  [ -e "$d/$kept" ] || { echo "FAIL destroyed: $kept"; exit 1; }
done
# every user-scope server is dropped, not only the ones our manifest owns
grep -qF 'mcp remove --scope user context7' "$CLAUDE_FAKE_LOG" || { echo "FAIL mcp-ours-not-removed"; exit 1; }
grep -qF 'mcp remove --scope user stray'    "$CLAUDE_FAKE_LOG" || { echo "FAIL mcp-stray-not-removed"; exit 1; }
# legacy file: only mcpServers goes, everything else and the mode survive
python3 -c 'import json,sys;d=json.load(open(sys.argv[1]));assert "mcpServers" not in d,d;assert d["oauthAccount"]=={"e":"x"};assert d["projects"]=={"p":1}' "$h/.claude.json" \
  || { echo "FAIL legacy-surgery"; exit 1; }
[ "$(stat -c %a "$h/.claude.json")" = 600 ] || { echo "FAIL legacy-mode-changed"; exit 1; }
# backup: strays are recoverable
[ -f "$b/vanilla/skills/ges-esp/SKILL.md" ] || { echo "FAIL stray-not-backed-up"; exit 1; }
[ -f "$b/vanilla/CLAUDE.md" ] || { echo "FAIL claudemd-not-backed-up"; exit 1; }
[ -f "$b/vanilla/plugins/config.json" ] || { echo "FAIL plugins-not-backed-up"; exit 1; }
[ -f "$b/vanilla/skills/leftover/foo/SKILL.md" ] || { echo "FAIL leftover-skill-not-backed-up"; exit 1; }
# the profile's own .claude.json is backed up BEFORE its MCP servers are purged: a hand-added
# server's definition can carry env secrets, and `mcp remove` is as destructive as any rm here
[ -f "$b/vanilla/claude.json" ] || { echo "FAIL profile-claude-json-not-backed-up"; exit 1; }
python3 -c 'import json,sys
d=json.load(open(sys.argv[1]))
assert set((d.get("mcpServers") or {}).keys()) == {"context7","stray"}, d' "$b/vanilla/claude.json" \
  || { echo "FAIL profile-claude-json-backup-missing-servers"; exit 1; }
# the legacy file is backed up too: closes a separately deferred finding
[ -f "$b/vanilla/legacy-claude.json" ] || { echo "FAIL legacy-claude-json-not-backed-up"; exit 1; }

# an already-clean directory is not an error: absent files are the normal steady state
( export CLAUDEFILES_TARGET="$d" CLAUDE_CONFIG_DIR="$d"; clean_profile vanilla ) >/dev/null \
  || { echo "FAIL clean_profile-not-idempotent"; exit 1; }

# fail-closed for a PROFILE, not only for the global wipe: if a backup copy dies mid-way, the
# profile must still be whole. Two passes (copy everything, then delete) are what guarantee it.
# The blocked destination must belong to a LATER path than the first: _CLEAN_PATHS starts with
# settings.json, so breaking that one cannot tell two passes from interleaved copy-and-delete —
# both would die on the first item, before deleting anything. Let settings.json copy through and
# break CLAUDE.md's destination instead: an interleaved implementation would already have deleted
# settings.json by the time it got there.
fd="$h/.claude-fc"; mkdir -p "$fd/skills/keep"
printf 'S' > "$fd/settings.json"; printf 'M' > "$fd/CLAUDE.md"; printf 'K' > "$fd/skills/keep/SKILL.md"
mkdir -p "$b/fc/CLAUDE.md/blocker"; chmod 500 "$b/fc/CLAUDE.md"
if ( export CLAUDEFILES_TARGET="$fd" CLAUDE_CONFIG_DIR="$fd"; clean_profile fc ) >/dev/null 2>&1; then
  chmod 700 "$b/fc/CLAUDE.md"; echo "FAIL profile-clean-not-fail-closed"; exit 1; fi
chmod 700 "$b/fc/CLAUDE.md"
[ -f "$b/fc/settings.json" ] || { echo "FAIL the earlier path never reached the backup"; exit 1; }
[ -f "$fd/settings.json" ] || { echo "FAIL settings deleted despite a later backup failure"; exit 1; }
[ -f "$fd/CLAUDE.md" ] || { echo "FAIL CLAUDE.md deleted despite a failed backup"; exit 1; }
[ -f "$fd/skills/keep/SKILL.md" ] || { echo "FAIL skills deleted despite a failed backup"; exit 1; }

# --- clean_verify: the audit. Always 0; every finding is a warn on stderr.
vd="$h/.claude"; mkdir -p "$vd/skills/context7-mcp"
# The baseline settings.json must carry exactly the vanilla template's top-level key set. Seeding
# it with unrelated keys would make check #4 fire from the very first call, and the drift assertion
# further down would then pass whether or not its mutation took effect.
python3 -c 'import json,sys;json.dump(json.load(open(sys.argv[1])),open(sys.argv[2],"w"))' \
  "$cf/claude/settings/settings.vanilla.template.json" "$vd/settings.json"
python3 -c 'import json,sys;json.dump({"context7":{}},open(sys.argv[1],"w"))' "$CLAUDEFILES_CONFIG_DIR/managed-mcp.vanilla.json"
python3 -c 'import json,sys;json.dump({"mcpServers":{"context7":{}}},open(sys.argv[1],"w"))' "$vd/.claude.json"
printf '{"flags":{"profile_super":true,"dotnet_skills":true,"codex_review":false,"codex_plugin":false}}' > "$CLAUDEFILES_CONFIG_DIR/secrets.json"

# a repo-owned skill is not drift; a stray one is
out="$(clean_verify vanilla "$cf" 2>&1)" || { echo "FAIL verify-nonzero"; exit 1; }
printf '%s' "$out" | grep -qF 'stray skill' && { echo "FAIL false-positive-on-repo-skill"; exit 1; }
printf '%s' "$out" | grep -qF "'rules/' is back" && { echo "FAIL rules-false-positive"; exit 1; }
mkdir -p "$vd/skills/ges-esp"
out="$(clean_verify vanilla "$cf" 2>&1)"
printf '%s' "$out" | grep -qF "stray skill 'ges-esp'" || { echo "FAIL stray-skill-not-reported"; exit 1; }
rm -rf "$vd/skills/ges-esp"

mkdir -p "$vd/skills/claudefiles/.claude-plugin"; printf '{"name":"claudefiles"}' > "$vd/skills/claudefiles/.claude-plugin/plugin.json"
out="$(clean_verify vanilla "$cf" 2>&1)"
printf '%s' "$out" | grep -qF "stray skill 'claudefiles'" && { echo "FAIL generated-plugin-flagged-as-stray"; exit 1; }
rm -f "$vd/skills/claudefiles/.claude-plugin/plugin.json"
out="$(clean_verify vanilla "$cf" 2>&1)"
printf '%s' "$out" | grep -qF "stray skill 'claudefiles'" || { echo "FAIL claudefiles-without-manifest-not-reported"; exit 1; }
rm -rf "$vd/skills/claudefiles"

# a dir the repo never creates coming back
mkdir -p "$vd/rules"
out="$(clean_verify vanilla "$cf" 2>&1)"
printf '%s' "$out" | grep -qF "'rules/' is back" || { echo "FAIL rules-not-reported"; exit 1; }
rm -rf "$vd/rules"

# live MCP set drifting from the manifest
python3 -c 'import json,sys;json.dump({"mcpServers":{"context7":{},"extra":{}}},open(sys.argv[1],"w"))' "$vd/.claude.json"
out="$(clean_verify vanilla "$cf" 2>&1)"
printf '%s' "$out" | grep -qF 'MCP servers differ' || { echo "FAIL mcp-drift-not-reported"; exit 1; }
python3 -c 'import json,sys;json.dump({"mcpServers":{"context7":{}}},open(sys.argv[1],"w"))' "$vd/.claude.json"
# restored to match the manifest: an implementation that warned unconditionally must not pass here
out="$(clean_verify vanilla "$cf" 2>&1)"
printf '%s' "$out" | grep -qF 'MCP servers differ' && { echo "FAIL mcp-drift-false-positive"; exit 1; }

# a key the template does not own surviving in settings.json. Both directions, or the assertion
# proves nothing: silent on a template-shaped file, loud once one extra key appears.
out="$(clean_verify vanilla "$cf" 2>&1)"
printf '%s' "$out" | grep -qF 'settings.json keys' && { echo "FAIL settings-drift-false-positive"; exit 1; }
python3 -c 'import json,sys;p=sys.argv[1];d=json.load(open(p));d["junk"]=1;json.dump(d,open(p,"w"))' "$vd/settings.json"
out="$(clean_verify vanilla "$cf" 2>&1)"
printf '%s' "$out" | grep -qF 'settings.json keys' || { echo "FAIL settings-drift-not-reported"; exit 1; }

# kb: env/permissions live in settings.json but not in the template. With a kb manifest that is
# ownership, without one it is drift like any other key — and the exemption is entry-level, so an
# entry the manifest does not record still gets reported.
python3 - "$vd/settings.json" "$cf/claude/settings/settings.vanilla.template.json" <<'PY'
import json,sys
d=json.load(open(sys.argv[2]))
d["env"]={"CLAUDE_CODE_REMOTE_MEMORY_DIR":"/tmp/kb"}
d["permissions"]={"allow":["Read(//tmp/kb/**)"]}
json.dump(d, open(sys.argv[1],"w"), indent=2)
PY
out="$(clean_verify vanilla "$cf" 2>&1)"
printf '%s' "$out" | grep -qF 'settings.json keys' || { echo "FAIL kb-keys-without-manifest-not-reported"; exit 1; }
printf '%s' '{"env":["CLAUDE_CODE_REMOTE_MEMORY_DIR"],"env_prev":{},"permissions_allow":["Read(//tmp/kb/**)"]}' \
  > "$(_kb_manifest vanilla)"
out="$(clean_verify vanilla "$cf" 2>&1)"
printf '%s' "$out" | grep -qF 'settings.json keys' && { echo "FAIL kb-keys-reported-as-drift"; exit 1; }
python3 -c 'import json,sys;p=sys.argv[1];d=json.load(open(p));d["env"]["SOMETHING_ELSE"]="1";json.dump(d,open(p,"w"),indent=2)' "$vd/settings.json"
out="$(clean_verify vanilla "$cf" 2>&1)"
printf '%s' "$out" | grep -qF 'kb does not own' || { echo "FAIL unowned-entry-not-reported"; exit 1; }
rm -f "$(_kb_manifest vanilla)"

# kb: rules/ holding nothing but the two files kb owns is not drift; anything else is, and the file
# name alone must not buy the exemption
printf '%s' '{"env":["CLAUDE_CODE_REMOTE_MEMORY_DIR"],"env_prev":{},"permissions_allow":[]}' > "$(_kb_manifest vanilla)"
mkdir -p "$vd/rules"
printf '<!-- claudefiles-managed: kb -->\n' > "$vd/rules/kb.md"
ln -sfn "$h/kb-vault/global/INDEX.md" "$vd/rules/kb-index.md"
out="$(clean_verify vanilla "$cf" 2>&1)"
printf '%s' "$out" | grep -qF "'rules/' is back" && { echo "FAIL kb-rules-reported-as-drift"; exit 1; }
printf 'foreign\n' > "$vd/rules/other.md"
out="$(clean_verify vanilla "$cf" 2>&1)"
printf '%s' "$out" | grep -qF "'rules/' is back" || { echo "FAIL foreign-rule-not-reported"; exit 1; }
rm -f "$vd/rules/other.md"
printf 'hand written\n' > "$vd/rules/kb.md"
out="$(clean_verify vanilla "$cf" 2>&1)"
printf '%s' "$out" | grep -qF "'rules/' is back" || { echo "FAIL unmarked-kb-md-not-reported"; exit 1; }
rm -rf "$vd/rules" "$(_kb_manifest vanilla)"

# kb: the vault lives outside every profile dir, so the eraser must never reach it
kbv="$h/kb-vault"; mkdir -p "$kbv/global"; printf 'precious\n' > "$kbv/global/note.md"
CLAUDEFILES_TARGET="$vd" clean_profile vanilla >/dev/null 2>&1
[ -f "$kbv/global/note.md" ] || { echo "FAIL clean wiped the vault"; exit 1; }

# plugins: coverage of what the profile's own enabledPlugins declares. plugins_apply swallows
# install errors, and after a clean the plugins/ dir is gone, so a silent loss must be visible here.
sd="$h/.claude-super"; mkdir -p "$sd/skills"
python3 -c 'import json,sys;json.dump({"enabledPlugins":{"superpowers@claude-plugins-official":True,"dotnet@dotnet-agent-skills":True}},open(sys.argv[1],"w"))' "$sd/settings.json"
: > "$(fake_state_dir "$sd")/plugins"
out="$(clean_verify super "$cf" 2>&1)"
printf '%s' "$out" | grep -qF "plugin 'superpowers@claude-plugins-official' is NOT installed" \
  || { echo "FAIL missing-plugin-not-reported"; exit 1; }
printf 'superpowers@claude-plugins-official\ndotnet@dotnet-agent-skills\n' > "$(fake_state_dir "$sd")/plugins"
out="$(clean_verify super "$cf" 2>&1)"
printf '%s' "$out" | grep -qF 'is NOT installed' && { echo "FAIL false-positive-on-installed-plugins"; exit 1; }

# --- clean_warn_unselected: a profile left out of this run keeps its transcripts, so it is never
# deleted — but staying dirty silently would be a lie about what "clean install" just did.
mkdir -p "$h/.claude-super"
out="$(clean_warn_unselected vanilla 2>&1)" || { echo "FAIL warn-unselected-nonzero"; exit 1; }
printf '%s' "$out" | grep -qF "$h/.claude-super" || { echo "FAIL unselected-profile-not-reported"; exit 1; }
out="$(clean_warn_unselected vanilla super 2>&1)"
printf '%s' "$out" | grep -qF "$h/.claude-super" && { echo "FAIL selected-profile-reported"; exit 1; }
[ -d "$h/.claude-super" ] || { echo "FAIL unselected-profile-deleted"; exit 1; }

echo "PASS test-clean"
