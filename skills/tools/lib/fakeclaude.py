import json
import os
import sys
import time

store, conf, state, args = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4:]
MARKETS = {
    "anthropics/claude-plugins-official": "claude-plugins-official",
    "dotnet/skills": "dotnet-agent-skills",
    "openai/codex-plugin-cc": "openai-codex",
}


def lines(name):
    try:
        with open(os.path.join(state, name)) as f:
            return [line.strip() for line in f if line.strip()]
    except FileNotFoundError:
        return []


def add_line(name, value):
    if value not in lines(name):
        with open(os.path.join(state, name), "a") as f:
            f.write(value + "\n")


def load(path):
    try:
        with open(path) as f:
            return json.load(f)
    except (FileNotFoundError, ValueError):
        return {}


def save(path, data):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        json.dump(data, f, indent=2)


def settings_write(key, sub, value):
    if os.environ.get("CLAUDE_FAKE_SETTINGS_WRITES", "1") != "1":
        return
    path = os.path.join(conf, "settings.json")
    data = load(path)
    data.setdefault(key, {})[sub] = value
    save(path, data)


def skills_dir_plugins():
    base = os.path.join(conf, "skills")
    found = []
    if os.path.isdir(base):
        for entry in sorted(os.listdir(base)):
            manifest = os.path.join(base, entry, ".claude-plugin", "plugin.json")
            if os.path.isfile(manifest):
                found.append((load(manifest).get("name", entry), os.path.join(base, entry)))
    return found


def plugin_servers():
    found = {}
    for name, path in skills_dir_plugins():
        for server, cfg in (load(os.path.join(path, ".mcp.json")).get("mcpServers") or {}).items():
            found[f"plugin:{name}:{server}"] = cfg
    return found


def status():
    return {"ok": "✔ Connected", "unknown": "✗ Failed to connect"}.get(
        os.environ.get("CLAUDE_FAKE_MCP_AUTH", "needs"), "! Needs authentication")


def add_market(src):
    name = MARKETS.get(src, src)
    if name not in lines("marketplaces"):
        add_line("marketplaces", name)
        settings_write("extraKnownMarketplaces", name, {"source": {"source": "github", "repo": src}})
    return name


SESSIONS = os.path.join(state, "sessions.json")


def sessions():
    return load(SESSIONS).get("sessions", [])


def keep_sessions(items):
    save(SESSIONS, {"sessions": items})


def journal(name, entry):
    with open(os.path.join(state, name), "a") as f:
        f.write(json.dumps(entry, ensure_ascii=False) + "\n")


def launch_background(rest):
    journal("launches.jsonl", {"args": rest, "cwd": os.getcwd()})
    if os.environ.get("CLAUDE_FAKE_BG_FAIL") == "1":
        print("Workspace not trusted.", file=sys.stderr)
        sys.exit(1)
    items = sessions()
    options = rest[:rest.index("--")] if "--" in rest else rest
    resumed = options[options.index("--resume") + 1] if "--resume" in options else None
    if resumed and not any(resumed in (s["id"], s["sessionId"]) for s in items):
        short, uid = resumed[:8], resumed
    else:
        short = "%08x" % (len(lines("launches.jsonl")) + 0xa0)
        uid = short + "-0000-4000-8000-000000000000"
    name = options[options.index("--name") + 1] if "--name" in options else rest[-1][:40]
    items.append({"id": short, "sessionId": uid, "name": name, "kind": "background", "cwd": os.getcwd(),
                  "state": "working", "pid": os.getpid()})
    keep_sessions(items)
    print("Starting background service…")
    print("backgrounded · %s · %s" % (short, name))


def session_command(command, target):
    journal("calls.jsonl", [command, target])
    items = sessions()
    match = [s for s in items if target in (s["id"], s["sessionId"])]
    if not match:
        print("no session " + target, file=sys.stderr)
        sys.exit(1)
    if command == "stop":
        for s in match:
            s["state"] = "stopped"
            s.pop("pid", None)
    elif os.environ.get("CLAUDE_FAKE_RM_FAILS") == "1":
        sys.exit(1)
    else:
        items = [s for s in items if s not in match]
    keep_sessions(items)


def print_mode():
    journal("prints.jsonl", {"args": args, "cwd": os.getcwd()})
    path = os.environ.get("CLAUDE_FAKE_PRINT")
    if path:
        with open(path) as f:
            sys.stdout.write(f.read())
    sys.exit(int(os.environ.get("CLAUDE_FAKE_PRINT_RC", "0")))


a = args + ["", "", "", ""]
options = args[:args.index("--")] if "--" in args else args
if os.environ.get("CLAUDE_FAKE_HANG") and a[1] == os.environ["CLAUDE_FAKE_HANG"]:
    time.sleep(600)
if a[0] == "--version":
    print(os.environ.get("CLAUDE_FAKE_VERSION", "2.1.329") + " (Claude Code)")
elif "--bg" in options:
    rest = list(args)
    rest.remove("--bg")
    launch_background(rest)
elif a[0] in ("-p", "--print"):
    print_mode()
elif a[0] == "agents":
    print(json.dumps(sessions()))
elif a[0] in ("stop", "rm"):
    session_command(a[0], a[1])
elif a[0] == "plugin" and a[1] == "list":
    installed = [] if os.environ.get("CLAUDE_FAKE_NO_PLUGINS") == "1" else lines("plugins")
    if "--json" in args:
        items = [{"id": i, "version": "1.0.0", "scope": "user", "enabled": True} for i in installed]
        items += [{"id": f"{n}@skills-dir", "version": "unknown", "scope": "user", "enabled": True}
                  for n, _ in skills_dir_plugins()]
        print(json.dumps(items))
    else:
        for i in installed:
            print(i)
        for n, _ in skills_dir_plugins():
            print(f"{n}@skills-dir")
elif a[0] == "plugin" and a[1] == "marketplace":
    if a[2] == "add":
        add_market(a[3])
    elif a[2] == "list":
        for m in lines("marketplaces"):
            print(m)
elif a[0] == "plugin" and a[1] == "install":
    target = a[2]
    if "--marketplace" in args:
        target = f"{target}@{add_market(args[args.index('--marketplace') + 1])}"
    add_line("plugins", target)
    settings_write("enabledPlugins", target, True)
elif a[0] == "mcp" and a[1] == "list":
    for name in (load(store).get("mcpServers") or {}):
        print(f"{name}: fake - {status()}")
    for name in plugin_servers():
        print(f"{name}: fake - {status()}")
elif a[0] == "mcp" and a[1] == "add-json":
    data = load(store)
    data.setdefault("mcpServers", {})[args[-2]] = json.loads(args[-1])
    save(store, data)
elif a[0] == "mcp" and a[1] == "remove":
    data = load(store)
    servers = data.get("mcpServers") or {}
    if args[-1] not in servers:
        print(f"No MCP server found with name: {args[-1]}", file=sys.stderr)
        sys.exit(1)
    del servers[args[-1]]
    save(store, data)
elif a[0] == "mcp" and a[1] == "get":
    if a[2] in (load(store).get("mcpServers") or {}):
        scope = "User config (available in all your projects)"
    elif a[2] in plugin_servers():
        scope = "Dynamic config (from command line)"
    else:
        print(f"No MCP server found with name: {a[2]}")
        sys.exit(1)
    print(f"{a[2]}:\n  Scope: {scope}\n  Status: {status()}")
elif os.environ.get("CLAUDE_FAKE_STRICT") == "1":
    print("fakeclaude: unsupported call: " + " ".join(args), file=sys.stderr)
    sys.exit(2)
sys.exit(0)
