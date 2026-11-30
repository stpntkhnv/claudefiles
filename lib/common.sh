# common.sh — shared helpers for setup.sh modules. Source, don't execute.
log()  { printf '==> %s\n' "$*"; }
warn() { printf 'WARN: %s\n' "$*" >&2; }
die()  { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
require_cmd() { command -v "$1" >/dev/null 2>&1 || die "required command not found: $1"; }
claude_bin() { command -v claude 2>/dev/null || echo "$HOME/.npm-global/bin/claude"; }

cli_run() {
  local secs="${CLAUDEFILES_CLI_TIMEOUT:-$1}"; shift
  timeout --foreground "$secs" "$(claude_bin)" "$@" < /dev/null
}

claude_version_ok() {
  local cb v
  cb="$(claude_bin)"
  [ -x "$cb" ] || return 0
  v="$(cli_run 30 --version 2>/dev/null | awk 'NR==1{print $1}')"
  python3 -c 'import sys
def t(s): return tuple(int(x) for x in s.split("."))
try: sys.exit(0 if t(sys.argv[1]) >= t("2.1.329") else 1)
except ValueError: sys.exit(1)' "$v"
}

# _has_token <needle> — read whitespace-delimited tokens from stdin; exit 0 iff any token == needle.
# Fixed-string + whole-token (no regex, no substring): 'x@y-official' never matches 'x@y-official-z'.
# Empty stdin (e.g. a failed `... list || true`) -> no tokens -> exit 1.
_has_token() {
  local needle="$1" line
  local -a toks
  while read -r line; do
    read -ra toks <<<"$line"
    for tok in "${toks[@]}"; do [ "$tok" = "$needle" ] && return 0; done
  done
  return 1
}
