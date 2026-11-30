import json
import sys


def load(path):
    try:
        with open(path) as f:
            return json.load(f)
    except (OSError, ValueError):
        return {}


def plugins(settings_path):
    try:
        listed = json.loads(sys.stdin.read() or "[]")
    except ValueError:
        print("WARN cannot read `claude plugin list --json` -- run it by hand to see the error")
        return
    by_id = {p.get("id"): p for p in listed if isinstance(p, dict)}
    wanted = [k for k, v in (load(settings_path).get("enabledPlugins") or {}).items() if v]
    for pid in wanted:
        p = by_id.get(pid)
        if not p:
            print(f"WARN plugin {pid} is not installed -- rerun setup.sh")
        elif not p.get("enabled", False):
            print(f"WARN plugin {pid} is disabled -- claude plugin enable {pid}")
        else:
            print(f"INFO plugin {pid} {p.get('version', 'unknown')}")
    if "claudefiles@skills-dir" in by_id:
        print("OK generated plugin loaded")
    else:
        print("WARN generated plugin not loaded -- rerun setup.sh")


def mcp(mcp_path, profile):
    text = sys.stdin.read().splitlines()
    names = list((load(mcp_path).get("mcpServers") or {}).keys())
    login = "claude" if profile == "vanilla" else f"claude-{profile}"
    for name in names:
        sid = f"plugin:claudefiles:{name}"
        line = next((l for l in text if l.startswith(sid + ":")), None)
        if line is None:
            print(f"WARN {sid} is not listed -- rerun setup.sh")
            continue
        state = line.rsplit(" - ", 1)[-1].strip()
        if "Connected" in state:
            print(f"OK {sid} connected")
        elif "Needs authentication" in state:
            print(f"WARN {sid} needs authentication -- {login} mcp login {sid}")
        else:
            print(f"WARN {sid}: {state} -- {login} mcp get {sid}")


if sys.argv[1] == "plugins":
    plugins(sys.argv[2])
elif sys.argv[1] == "mcp":
    mcp(sys.argv[2], sys.argv[3])
