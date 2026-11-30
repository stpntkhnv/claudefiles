#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"; cf="$(cd "$here/../.." && pwd)"
source "$cf/skills/tools/lib/faketools.bash"; setup_fixture_home >/dev/null; h="$HOME"
export CLAUDEFILES_CONTAINER=0   # the suite may itself run inside distrobox; pin the detection
# fake pacman/sudo so the deps phase can never mutate the real system: if any phase shelled out
# to pacman/sudo it would append to $PACLOG, and the assertion near the end would fail. What
# this proves: a full non-interactive (ASSUME_TTY=0) run of setup.sh is a clean no-op — no phase
# invokes pacman/sudo. NOTE: on a fully-provisioned box every dep is already present, so
# deps_apply never even reaches _offer_install here; the branch-level guarantee that a *missing*
# dep under no-TTY prints a manual command and never shells out is proven directly by
# test-deps.sh case D (missing node/npx on an isolated PATH + ASSUME_TTY=0 -> empty PACLOG).
# Only the SECOND run's PACLOG is asserted (it is truncated at "only the SECOND run" below).
export PACLOG="$h/pac.log"; : > "$PACLOG"
cat > "$h/bin/pacman" <<'EOF'
#!/usr/bin/env bash
printf 'pacman %s\n' "$*" >> "$PACLOG"
exit 0
EOF
cat > "$h/bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf 'sudo %s\n' "$*" >> "$PACLOG"
exec "$@"
EOF
chmod +x "$h/bin/pacman" "$h/bin/sudo"; hash -r 2>/dev/null || true
# seed non-interactive config so no prompt is needed
mkdir -p "$h/.config/claudefiles"
mkdir -p "$h/main" "$h/system"
cat > "$h/.config/claudefiles/secrets.json" <<'EOF'
{ "flags": {"profile_super":true,"context7":true,"playwright":true,"azure_mcp":false,"ado":false,"dotnet_skills":true,"codex_review":true,"codex_plugin":false,"linear":false,"kb":true},
  "kb": {"vault_path": "SET-BELOW", "context": "work", "machine": "box", "reviewer": true},
  "context7_api_key":"", "ado":{"email":"","orgs":[],"pat":{}} }
EOF
# The vault has to live inside the fixture HOME, and a quoted heredoc expands nothing.
python3 - "$h/.config/claudefiles/secrets.json" "$h/kb" <<'PY'
import json,sys
p=sys.argv[1]; d=json.load(open(p)); d["kb"]["vault_path"]=sys.argv[2]
json.dump(d, open(p,"w"), indent=2)
PY
mkdir -p "$h/main/.claude/rules" "$h/system/.claude/rules"
ln -s "$h/kb/contexts/work/INDEX.md" "$h/main/.claude/rules/context-index.md"
ln -s "$h/kb/machine/box/INDEX.md" "$h/system/.claude/rules/machine-index.md"
mkdir -p "$h/.local/bin" "$h/.claude-g"
printf '#!/usr/bin/env bash\n# claudefiles-managed-wrapper\nexec true\n' > "$h/.local/bin/claude-g"
printf '{}' > "$h/.config/claudefiles/managed-mcp.g.json"
printf '{"mcpServers":{"context7":{}}}' > "$h/.claude.json"
printf '{"context7":{}}' > "$h/.config/claudefiles/managed-mcp.json"
CLAUDEFILES_ASSUME_TTY=0 bash "$cf/setup.sh" --non-interactive
[ -z "$(fake_mcp_names "$h/.claude.json")" ] || { echo "FAIL legacy registration kept"; exit 1; }
[ ! -e "$h/.config/claudefiles/managed-mcp.json" ] || { echo "FAIL legacy manifest kept"; exit 1; }
cp "$h/.claude/settings.json" "$h/first.json"
cp "$h/.claude-super/settings.json" "$h/first-super.json"
cp "$h/.claude/CLAUDE.md" "$h/first-claudemd.md" 2>/dev/null || : > "$h/first-claudemd.md"
cp -a "$h/.claude/rules" "$h/first-rules"
cp "$h/.bashrc" "$h/first-bashrc"
cp "$h/.profile" "$h/first-profile"
cp -a "$h/.config/systemd/user" "$h/first-units"
# No dotfiles installation or registry is present. setup.sh itself must activate plain Claude.
shim="$(bash --noprofile --norc -c '. "$HOME/.profile"; type -P claude')"
[ "$shim" = "$h/.local/share/claudefiles-runtime/bin/claude" ] \
  || { echo "FAIL setup did not activate the memory launcher"; exit 1; }
for f in kb_homes.py kb_vault.py kb_history.py kb_tasks.py kb_apply.py kb_review.py kb-curate.md; do
  [ -f "$h/.local/share/claudefiles-runtime/$f" ] || { echo "FAIL runtime misses $f"; exit 1; }
done
grep -q 'Automatic run' "$h/.local/share/claudefiles-runtime/kb-curate.md" \
  || { echo "FAIL runtime carries an old kb-curate text"; exit 1; }
mkdir -p "$h/arbitrary/sources"
git -C "$h/arbitrary/sources" init -q
git -C "$h/arbitrary/sources" remote add origin 'git@github.com:example/fresh-project.git'
record="$(cd "$h/arbitrary/sources" && "$h/.local/bin/claudefiles-kb" resolve --vault "$h/kb")"
python3 -c 'import json,sys;p=json.loads(sys.argv[1]);assert p["automatic"] and p["memory"].startswith("repositories/fresh-project-")' "$record"
[ ! -e "$h/kb/repositories.json" ] || { echo "FAIL registration required for a new project"; exit 1; }
cp "$h/.claude-super/CLAUDE.md" "$h/first-super-claudemd.md" 2>/dev/null || : > "$h/first-super-claudemd.md"
cp -a "$h/.claude-super/rules" "$h/first-super-rules"
cp -a "$h/.claude/skills/claudefiles" "$h/first-plugin"; cp -a "$h/.claude-super/skills/claudefiles" "$h/first-super-plugin"
: > "$CLAUDE_FAKE_LOG"                       # capture only the SECOND run's claude calls
: > "$PACLOG"                                # and only the SECOND run's pacman/sudo calls
CLAUDEFILES_ASSUME_TTY=0 bash "$cf/setup.sh" --non-interactive
diff "$h/first-bashrc" "$h/.bashrc" || { echo "FAIL shell setup not idempotent"; exit 1; }
diff "$h/first-profile" "$h/.profile" || { echo "FAIL login shell setup not idempotent"; exit 1; }
diff "$h/first.json" "$h/.claude/settings.json" || { echo "FAIL settings not idempotent"; exit 1; }
diff "$h/first-super.json" "$h/.claude-super/settings.json" || { echo "FAIL super settings not idempotent"; exit 1; }
diff -r "$h/first-plugin" "$h/.claude/skills/claudefiles" || { echo "FAIL plugin not idempotent"; exit 1; }
diff -r "$h/first-super-plugin" "$h/.claude-super/skills/claudefiles" || { echo "FAIL super plugin not idempotent"; exit 1; }
for p in .claude .claude-super; do
  python3 -c 'import json,sys;assert "hooks" not in json.load(open(sys.argv[1]))' "$h/$p/settings.json" || { echo "FAIL $p settings carry hooks"; exit 1; }
done
diff "$h/first-claudemd.md" <(cat "$h/.claude/CLAUDE.md" 2>/dev/null) || { echo "FAIL CLAUDE.md not idempotent"; exit 1; }
diff "$h/first-super-claudemd.md" <(cat "$h/.claude-super/CLAUDE.md" 2>/dev/null) || { echo "FAIL super CLAUDE.md not idempotent"; exit 1; }
diff -r "$h/first-rules" "$h/.claude/rules" || { echo "FAIL rules not idempotent"; exit 1; }
diff -r "$h/first-super-rules" "$h/.claude-super/rules" || { echo "FAIL super rules not idempotent"; exit 1; }
for p in .claude .claude-super; do
  python3 -c 'import json,sys;json.load(open(sys.argv[1]))["mcpServers"]' "$h/$p/skills/claudefiles/.mcp.json" || { echo "FAIL $p plugin has no mcp"; exit 1; }
done
ls "$h/.config/claudefiles"/managed-mcp*.json >/dev/null 2>&1 && { echo "FAIL manifests left"; exit 1; }
diff -r "$h/first-units" "$h/.config/systemd/user" || { echo "FAIL review units not idempotent"; exit 1; }
grep -q 'enable --now claudefiles-kb-snapshot.timer' "$h/.systemctl.log" || { echo "FAIL snapshot timer not enabled"; exit 1; }
grep -q 'enable --now claudefiles-kb-review.timer' "$h/.systemctl.log" && { echo "FAIL review timer enabled before the first run"; exit 1; }
[ -d "$h/kb/projects" ] || { echo "FAIL kb vault not created"; exit 1; }
[ -f "$h/kb/global/INDEX.md" ] || { echo "FAIL kb global index not created"; exit 1; }
[ ! -L "$h/main/.claude/rules/context-index.md" ] || { echo "FAIL context umbrella link kept"; exit 1; }
[ ! -L "$h/system/.claude/rules/machine-index.md" ] || { echo "FAIL machine umbrella link kept"; exit 1; }
mkdir -p "$h/main/Scratch.Folder"
home_json="$(cd "$h/main/Scratch.Folder" && "$h/.local/bin/claudefiles-kb" home)"
python3 -c 'import json,sys;d=json.loads(sys.argv[1]);assert d["memory"]=="contexts/work/projects/scratch-folder",d' "$home_json" \
  || { echo "FAIL a folder without Git under main has no project home"; exit 1; }
for p in vanilla super; do
  d="$h/.claude"; [ "$p" = vanilla ] || d="$h/.claude-$p"
  python3 -c 'import json,sys
d=json.load(open(sys.argv[1]))
sys.exit(0 if d.get("env",{}).get("CLAUDE_CODE_REMOTE_MEMORY_DIR")==sys.argv[2] else 1)' \
    "$d/settings.json" "$h/kb" || { echo "FAIL kb env missing in $p"; exit 1; }
done
# 2nd run must not re-install the plugin or re-add MCP (stateful fake reflects prior state, finding 7)
grep -q "plugin install" "$CLAUDE_FAKE_LOG" && { echo "FAIL reinstalled plugin on 2nd run"; exit 1; }
grep -q "mcp add-json"    "$CLAUDE_FAKE_LOG" && { echo "FAIL re-added MCP on 2nd run"; exit 1; }
grep -q "mcp remove"      "$CLAUDE_FAKE_LOG" && { echo "FAIL removed MCP on 2nd run"; exit 1; }
# no phase shelled out to pacman/sudo on the 2nd run (clean no-op; the missing-dep/no-TTY branch
# itself — print manual, never install — is proven in test-deps.sh case D, not re-proven here)
[ -s "$PACLOG" ] && { echo "FAIL deps phase invoked pacman/sudo in no-TTY"; cat "$PACLOG"; exit 1; }
python3 -c 'import json,sys;json.load(open(sys.argv[1]))' "$h/.claude/settings.json"

[ -d "$h/.claude-g" ] || { echo "FAIL setup touched the old g dir"; exit 1; }
[ -e "$h/.local/bin/claude-g" ] && { echo "FAIL g wrapper survived"; exit 1; }
[ -e "$h/.config/claudefiles/managed-mcp.g.json" ] && { echo "FAIL g mcp manifest survived"; exit 1; }
grep -qs "claudefiles:vision" "$h/.claude-super/CLAUDE.md" && { echo "FAIL super carries a vision block"; exit 1; }
[ -f "$h/.claude/rules/personal.md" ] || { echo "FAIL vanilla personal rule missing"; exit 1; }
[ -f "$h/.claude-super/rules/codex-review.md" ] || { echo "FAIL super codex-review rule missing"; exit 1; }

# --- clean install, end to end through the real setup.sh.
# Plant exactly the junk a clean install exists to remove, then answer every question the way the
# seeded secrets.json was configured: same answers -> byte-identical result, which is what makes
# the diffs below meaningful.
# Every SELECTED profile gets drift planted: asserting only vanilla would pass even if the wiring
# cleaned vanilla and silently skipped super.
mkdir -p "$h/.claude/skills/ges-esp" "$h/.claude/rules" \
         "$h/.claude-super/skills/ges-esp"
printf 'STRAY' > "$h/.claude/skills/ges-esp/SKILL.md"
printf 'STRAY' > "$h/.claude-super/skills/ges-esp/SKILL.md"
printf 'RULE'  > "$h/.claude/rules/context7.md"
printf 'BAK'   > "$h/.claude/settings.json.bak.20260101-000000"
python3 -c 'import json,sys;p=sys.argv[1];d=json.load(open(p));d["junkKey"]=1;json.dump(d,open(p,"w"))' "$h/.claude/settings.json"
printf '\nhand-written line\n' >> "$h/.claude/CLAUDE.md"
printf 'CREDS' > "$h/.claude/.credentials.json"; printf 'HIST' > "$h/.claude/history.jsonl"
mkdir -p "$h/.claude/projects/keepme"
: > "$CLAUDE_FAKE_LOG"; : > "$PACLOG"
# answers: confirm word, super y, dotnet y, codex_review y, codex_plugin n, playwright y,
# azure n, ado n, context7 y, context7 key (empty), linear n, kb y, vault path,
# kb.context, kb.machine, kb.reviewer. The order MUST track config_ensure_all. Trailing blanks absorb any
# dep prompt that a non-provisioned box might raise AFTER the config phase.
printf 'clean\ny\ny\ny\nn\ny\nn\nn\ny\n\nn\ny\n%s\nwork\nbox\ny\n\n\n\n' "$h/kb" | \
  CLAUDEFILES_ASSUME_TTY=1 CLAUDEFILES_CLEAN=1 CLAUDEFILES_CLEAN_SKIP_NET=1 bash "$cf/setup.sh"

[ -e "$h/.claude/skills/ges-esp" ] && { echo "FAIL clean kept a stray skill"; exit 1; }
[ -e "$h/.claude-super/skills/ges-esp" ] && { echo "FAIL clean skipped the super profile"; exit 1; }
# rules/ comes back by design once kb is on (it owns kb.md + kb-index.md there); what must NOT
# survive a clean is anything else, including the seeded context7.md above.
[ -e "$h/.claude/rules/context7.md" ] && { echo "FAIL clean kept a foreign rule"; exit 1; }
for f in "$h/.claude/rules"/*; do
  [ -e "$f" ] || [ -L "$f" ] || continue
  case "$(basename "$f")" in kb.md|kb-index.md|personal.md) ;; *) echo "FAIL clean kept $f"; exit 1 ;; esac
done
[ -e "$h/.claude/settings.json.bak.20260101-000000" ] && { echo "FAIL clean kept a settings backup"; exit 1; }
python3 -c 'import json,sys;d=json.load(open(sys.argv[1]));assert "junkKey" not in d,d' "$h/.claude/settings.json" \
  || { echo "FAIL clean kept an unknown settings key"; exit 1; }
grep -qs 'hand-written line' "$h/.claude/CLAUDE.md" && { echo "FAIL clean kept hand-written CLAUDE.md text"; exit 1; }
[ "$(cat "$h/.claude/.credentials.json")" = CREDS ] || { echo "FAIL clean touched credentials"; exit 1; }
[ "$(cat "$h/.claude/history.jsonl")" = HIST ] || { echo "FAIL clean touched history"; exit 1; }
[ -d "$h/.claude/projects/keepme" ] || { echo "FAIL clean touched projects/"; exit 1; }
[ -s "$PACLOG" ] && { echo "FAIL clean run invoked pacman/sudo"; cat "$PACLOG"; exit 1; }
# the backup is the whole safety net: the stray must be recoverable from it
bdir="$(ls -d "$h/.config/claudefiles/clean-backups"/*/ | head -1)"
[ -f "$bdir/vanilla/skills/ges-esp/SKILL.md" ] || { echo "FAIL stray not in the clean backup"; exit 1; }
[ -f "$bdir/global/secrets.json" ] || { echo "FAIL answers not in the clean backup"; exit 1; }
# same answers as the seeded run -> the rebuilt config is byte-identical to the pre-clean one
diff "$h/first.json" "$h/.claude/settings.json" || { echo "FAIL clean rebuild differs from a normal run"; exit 1; }
diff "$h/first-claudemd.md" <(cat "$h/.claude/CLAUDE.md" 2>/dev/null) || { echo "FAIL clean CLAUDE.md differs"; exit 1; }
diff -r "$h/first-rules" "$h/.claude/rules" || { echo "FAIL clean rules differ"; exit 1; }
# ...and a normal run right after a clean one is still a no-op
cp "$h/.claude/settings.json" "$h/post-clean.json"
CLAUDEFILES_ASSUME_TTY=0 bash "$cf/setup.sh" --non-interactive
diff "$h/post-clean.json" "$h/.claude/settings.json" || { echo "FAIL not idempotent after clean"; exit 1; }
echo "PASS test-setup-idempotent"
