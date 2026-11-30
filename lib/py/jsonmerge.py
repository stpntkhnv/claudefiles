#!/usr/bin/env python3
"""Merge a profile's managed keys over an existing settings.json, preserving unknown keys.
Usage: jsonmerge.py <template> <target> <dotnet:true|false> <codex_plugin:true|false> [<strip_legacy_hooks:true|false>]

- Keys present in the template are set (wholesale replace).
- REMOVABLE keys absent from the template are deleted from target (drops super machinery
  when a lighter profile omits them).
- model/effortLevel absent from the template are deleted ONLY when the target currently
  enables the superpowers plugin (i.e. a one-time super->vanilla migration); otherwise they
  are left untouched so a user's manual values survive steady-state re-runs."""
import json, os, re, sys

MANAGED = ["model", "effortLevel", "tui", "editorMode", "theme", "statusLine",
           "enabledPlugins", "extraKnownMarketplaces"]
REMOVABLE = {"enabledPlugins", "extraKnownMarketplaces"}
RESET_IF_SUPER = {"model", "effortLevel"}
SUPERPOWERS = "superpowers@claude-plugins-official"

LEGACY_HOOKS = [re.compile(r"^\S+/claude/hooks/detect-dotnet\.sh$"),
                re.compile(r"^paplay \S+/claude/sounds/ready\.wav >/dev/null 2>&1$")]


def legacy(entry):
    return isinstance(entry, dict) and isinstance(entry.get("command"), str) and \
        any(p.match(entry["command"]) for p in LEGACY_HOOKS)


def strip_legacy_hooks(settings):
    hooks = settings.get("hooks")
    if not isinstance(hooks, dict):
        return
    changed = False
    for event in list(hooks):
        groups = hooks[event]
        if not isinstance(groups, list):
            continue
        kept, touched = [], False
        for group in groups:
            entries = group.get("hooks") if isinstance(group, dict) else None
            if isinstance(entries, list):
                left = [e for e in entries if not legacy(e)]
                if len(left) != len(entries):
                    touched = True
                    if not left:
                        continue
                    group = {**group, "hooks": left}
            kept.append(group)
        if touched:
            changed = True
            if kept:
                hooks[event] = kept
            else:
                del hooks[event]
    if changed and not hooks:
        del settings["hooks"]


tmpl, target = sys.argv[1], sys.argv[2]
dotnet = len(sys.argv) > 3 and sys.argv[3] == "true"
codex_plugin = len(sys.argv) > 4 and sys.argv[4] == "true"
strip_hooks = len(sys.argv) > 5 and sys.argv[5] == "true"

template = json.load(open(tmpl))
if "enabledPlugins" in template:                 # gate optional plugins, keep marketplaces consistent
    if not dotnet:
        template["enabledPlugins"].pop("dotnet@dotnet-agent-skills", None)
        template.get("extraKnownMarketplaces", {}).pop("dotnet-agent-skills", None)
    if not codex_plugin:
        template["enabledPlugins"].pop("codex@openai-codex", None)
        template.get("extraKnownMarketplaces", {}).pop("openai-codex", None)

try:
    existing = json.load(open(target))
except FileNotFoundError:
    existing = {}
except json.JSONDecodeError as e:
    sys.stderr.write(f"corrupt JSON in {target}: {e}\n"); sys.exit(2)

was_super = bool(existing.get("enabledPlugins", {}).get(SUPERPOWERS))
out = dict(existing)                              # keep unknown keys
for k in MANAGED:
    if k in template:
        out[k] = template[k]
    elif k in REMOVABLE:
        out.pop(k, None)
    elif k in RESET_IF_SUPER and was_super:
        out.pop(k, None)

if strip_hooks:
    strip_legacy_hooks(out)

os.makedirs(os.path.dirname(target), exist_ok=True)
json.dump(out, open(target, "w"), indent=2)
