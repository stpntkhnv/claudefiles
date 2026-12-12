#!/usr/bin/env bash
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"; cf="$(cd "$here/../.." && pwd)"
source "$cf/skills/tools/lib/faketools.bash"; setup_fixture_home >/dev/null; h="$HOME"
export CLAUDEFILES_CONTAINER=0 CLAUDE_FAKE_MCP_AUTH=ok
mkdir -p "$h/.config/claudefiles"
for b in node npx; do printf '#!/usr/bin/env bash\nexit 0\n' > "$h/bin/$b"; chmod +x "$h/bin/$b"; done
printf '{}' > "$h/.claude/.credentials.json"
flags() {
  printf '{"flags":{"profile_super":true,"orchestration":%s,"context7":false,"playwright":false,"azure_mcp":false,"ado":false,"dotnet_skills":false,"codex_review":false,"linear":false,"kb":false}}' "$1" \
    > "$h/.config/claudefiles/secrets.json"
}
fail() { echo "FAIL $1"; exit 1; }
run() { CLAUDEFILES_ASSUME_TTY=0 bash "$cf/setup.sh" --non-interactive > "$h/setup.log" 2>&1 || { cat "$h/setup.log"; fail setup; }; }
doc() { bash "$cf/setup.sh" --doctor > "$h/doc.log" 2>&1; }
snap() { (cd "$h" && find .claude .claude-super .local -type f -exec sha256sum {} + 2>/dev/null | sort); }
rt="$h/.local/share/claudefiles-runtime"

flags true; run
grep -qxF '# claudefiles-orch' "$h/.local/bin/orch" || fail wrapper
[ -f "$rt/orch.py" ] || fail runtime
cmp -s "$rt/orch-acceptance.md" "$cf/claude/skills/executor/acceptance.md" || fail acceptance
for s in orchestrator executor; do
  [ -f "$h/.claude-super/skills/$s/SKILL.md" ] && [ -f "$h/.claude-super/skills/$s/.claudefiles" ] || fail "super skill $s"
  [ ! -e "$h/.claude/skills/$s" ] || fail "vanilla skill $s"
done
"$h/.local/bin/orch" --help > /dev/null 2>&1 || fail "orch --help"
before="$(snap)"; run; [ "$(snap)" = "$before" ] || fail idempotent
doc; grep -q '^WARN  orch' "$h/doc.log" && { cat "$h/doc.log"; fail "doctor warns on a healthy install"; }
printf 'x' >> "$rt/orch-acceptance.md"
doc; grep -q '^WARN  orch: .*orch-acceptance.md differs' "$h/doc.log" || { cat "$h/doc.log"; fail "doctor misses a changed prompt"; }
printf 'x' >> "$h/.claude-super/skills/executor/SKILL.md"
doc; grep -q '^WARN  orch: skill executor' "$h/doc.log" || { cat "$h/doc.log"; fail "doctor misses a changed skill"; }
run

mkdir -p "$h/main/orchestrator/demo/tasks/STS-1" "$h/.local/state/orch"
printf 'keep' > "$h/main/orchestrator/demo/tasks/STS-1/task.md"; printf '{}' > "$h/.local/state/orch/demo.lease"
flags false; run
[ ! -e "$h/.local/bin/orch" ] || fail "wrapper not removed"
[ ! -e "$rt/orch-acceptance.md" ] || fail "acceptance not removed"
for s in orchestrator executor; do [ ! -e "$h/.claude-super/skills/$s" ] || fail "super skill $s not removed"; done
[ "$(cat "$h/main/orchestrator/demo/tasks/STS-1/task.md")" = keep ] || fail "task data touched"
[ -f "$h/.local/state/orch/demo.lease" ] || fail "lease touched"
doc; grep -q '^WARN  orch' "$h/doc.log" && { cat "$h/doc.log"; fail "doctor warns when off"; }

printf '#!/usr/bin/env bash\necho mine\n' > "$h/.local/bin/orch"; chmod +x "$h/.local/bin/orch"
mkdir -p "$h/.claude-super/skills/executor"; printf 'mine' > "$h/.claude-super/skills/executor/SKILL.md"
flags true; run
[ "$("$h/.local/bin/orch")" = mine ] || fail "foreign wrapper overwritten"
[ "$(cat "$h/.claude-super/skills/executor/SKILL.md")" = mine ] || fail "foreign skill overwritten"
[ -f "$h/.claude-super/skills/orchestrator/.claudefiles" ] || fail "own skill skipped next to a foreign one"
cmp -s "$rt/orch-acceptance.md" "$cf/claude/skills/executor/acceptance.md" || fail "acceptance skipped next to a foreign wrapper"
grep -q 'skills/executor is not claudefiles-managed' "$h/setup.log" || fail "no warning about a foreign skill when on"
flags false; run
[ -e "$h/.local/bin/orch" ] || fail "foreign wrapper removed"
[ -e "$h/.claude-super/skills/executor/SKILL.md" ] || fail "foreign skill removed"
[ ! -e "$rt/orch-acceptance.md" ] || fail "acceptance left next to a foreign wrapper"
grep -q 'skills/executor is not claudefiles-managed' "$h/setup.log" && fail "warns about a foreign skill when off"
flags true; run
printf '{"flags":{"profile_super":false,"context7":false,"linear":false,"kb":false}}' > "$h/.config/claudefiles/secrets.json"
run
[ "$("$h/.local/bin/orch")" = mine ] || fail "foreign wrapper touched after super went off"
[ "$(cat "$h/.claude-super/skills/executor/SKILL.md")" = mine ] || fail "foreign skill touched after super went off"
[ ! -e "$h/.claude-super/skills/orchestrator" ] || fail "own skill left next to a foreign wrapper after super went off"
[ ! -e "$rt/orch-acceptance.md" ] || fail "acceptance left next to a foreign wrapper after super went off"
grep -q 'skills/executor is not claudefiles-managed' "$h/setup.log" && fail "warns about a foreign skill when super is off"

rm -rf "$h/.local/bin/orch" "$h/.claude-super/skills/executor"
flags true; run
[ -f "$h/.claude-super/skills/orchestrator/.claudefiles" ] || fail "skills before super goes off"
printf '{"flags":{"profile_super":false,"context7":false,"linear":false,"kb":false}}' > "$h/.config/claudefiles/secrets.json"
run
for s in orchestrator executor; do [ ! -e "$h/.claude-super/skills/$s" ] || fail "super skill $s left after super went off"; done
[ ! -e "$h/.local/bin/orch" ] || fail "wrapper left after super went off"
echo "PASS test-orch-setup"
