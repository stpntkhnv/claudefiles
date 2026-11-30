#!/usr/bin/env bash
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"; cf="$(cd "$here/../.." && pwd)"
source "$cf/skills/tools/lib/faketools.bash"; setup_fixture_home >/dev/null; h="$HOME"
source "$cf/lib/common.sh"; source "$cf/lib/rules.sh"
export CLAUDEFILES_TARGET="$h/p"; r="$h/p/rules"
rules_apply personal true "$_RULE_PERSONAL" || { echo "FAIL write"; exit 1; }
[ "$(head -1 "$r/personal.md")" = "<!-- claudefiles-managed: personal -->" ] || { echo "FAIL marker"; exit 1; }
grep -q "No em-dashes" "$r/personal.md" || { echo "FAIL text"; exit 1; }
ino="$(stat -c %i "$r/personal.md")"; rules_apply personal true "$_RULE_PERSONAL"
[ "$(stat -c %i "$r/personal.md")" = "$ino" ] || { echo "FAIL unchanged rule rewritten"; exit 1; }
rules_apply personal true "new text"; grep -qx "new text" "$r/personal.md" || { echo "FAIL update"; exit 1; }
rules_apply personal false; [ ! -e "$r/personal.md" ] || { echo "FAIL disable"; exit 1; }
rules_apply personal false || { echo "FAIL disable of an absent rule"; exit 1; }
printf 'my own\n' > "$r/codex-review.md"
err="$(rules_apply codex-review true "x" 2>&1)" && { echo "FAIL foreign file accepted"; exit 1; }
[ -n "$err" ] || { echo "FAIL no warning for a foreign file under an enabled rule"; exit 1; }
err="$(rules_apply codex-review false 2>&1)" && { echo "FAIL foreign file under a disabled rule reported as done"; exit 1; }
[ -z "$err" ] || { echo "FAIL warning for a foreign file under a disabled rule: $err"; exit 1; }
[ "$(cat "$r/codex-review.md")" = "my own" ] || { echo "FAIL foreign file touched"; exit 1; }
ln -s "$h/elsewhere" "$r/personal.md"
rules_apply personal true "x" 2>/dev/null && { echo "FAIL symlink accepted"; exit 1; }
[ ! -e "$h/elsewhere" ] || { echo "FAIL wrote through a symlink"; exit 1; }
err="$(rules_apply personal false 2>&1)"; [ -z "$err" ] && [ -L "$r/personal.md" ] || { echo "FAIL disabled rule with a symlink: $err"; exit 1; }
md="$h/CLAUDE.md"; export CLAUDEFILES_CLAUDE_MD="$md"
printf '# >>> dotfiles:tldraw >>>\nT\n# <<< dotfiles:tldraw <<<\n\n# >>> claudefiles:codex-review >>>\nC\n# <<< claudefiles:codex-review <<<\n\n# >>> claudefiles:vision >>>\nV\n# <<< claudefiles:vision <<<\n' > "$md"
claudemd_strip_legacy codex-review vision
[ "$(cat "$md")" = "$(printf '# >>> dotfiles:tldraw >>>\nT\n# <<< dotfiles:tldraw <<<')" ] || { echo "FAIL strip result"; cat -A "$md"; exit 1; }
printf 'top\n\n\n# >>> claudefiles:personal >>>\nP\n# <<< claudefiles:personal <<<\nafter\n\n\n' > "$md"
claudemd_strip_legacy personal
[ "$(cat -A "$md")" = "$(printf 'top\n\nafter\n\n\n' | cat -A)" ] || { echo "FAIL bytes outside the block changed"; cat -A "$md"; exit 1; }
printf 'only text\n\n\n' > "$md"; ino="$(stat -c %i "$md")"
claudemd_strip_legacy personal codex-review vision
[ "$(stat -c %i "$md")" = "$ino" ] && [ "$(cat -A "$md")" = "$(printf 'only text\n\n\n' | cat -A)" ] || { echo "FAIL file without blocks rewritten"; exit 1; }
printf '# >>> claudefiles:personal >>>\nP\n' > "$md"; claudemd_strip_legacy personal
grep -q 'claudefiles:personal' "$md" || { echo "FAIL unterminated block removed"; exit 1; }
rm -f "$md"; claudemd_strip_legacy personal; [ ! -e "$md" ] || { echo "FAIL created CLAUDE.md"; exit 1; }
echo "PASS test-rules"
