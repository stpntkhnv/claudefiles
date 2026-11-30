import json
import os
import shlex
import subprocess
import sys
import tempfile

NAME = "claudefiles"


class Refused(Exception):
    pass


def owned(d):
    if os.path.islink(d):
        return False
    if not os.path.exists(d):
        return True
    if not os.path.isdir(d):
        return False
    meta = os.path.join(d, ".claude-plugin")
    manifest = os.path.join(meta, "plugin.json")
    if os.path.islink(meta) or os.path.islink(manifest):
        return False
    if os.path.isfile(manifest):
        try:
            with open(manifest) as f:
                data = json.load(f)
            return isinstance(data, dict) and data.get("name") == NAME
        except (OSError, ValueError):
            return False
    return not os.listdir(d)


def subdir(base, name):
    path = os.path.join(base, name)
    if os.path.islink(path):
        raise Refused(path)
    os.makedirs(path, exist_ok=True)
    return path


def write(path, text, mode):
    if os.path.islink(path):
        raise Refused(path)
    try:
        with open(path) as f:
            same = f.read() == text
    except FileNotFoundError:
        same = False
    if same:
        os.chmod(path, mode)
        return
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path), prefix=".tmp-")
    try:
        with os.fdopen(fd, "w") as f:
            f.write(text)
        os.chmod(tmp, mode)
        os.replace(tmp, path)
    except BaseException:
        if os.path.exists(tmp):
            os.unlink(tmp)
        raise


def dump(obj):
    return json.dumps(obj, indent=2) + "\n"


def hooks(profile, root):
    wav = shlex.quote(os.path.join(root, "claude", "sounds", "ready.wav"))
    sound = {"type": "command", "command": f"paplay {wav} >/dev/null 2>&1", "async": True}
    events = {}
    if profile == "super":
        hook = shlex.quote(os.path.join(root, "claude", "hooks", "detect-dotnet.sh"))
        events["SessionStart"] = [{"hooks": [{"type": "command", "command": hook}]}]
    events["Stop"] = [{"hooks": [dict(sound)]}]
    events["Notification"] = [{"hooks": [dict(sound)]}]
    return {"hooks": events}


def servers(secrets, profile, root):
    out = subprocess.run([sys.executable, os.path.join(root, "claude", "mcp", "build_servers.py"), secrets, profile],
                         check=True, capture_output=True, text=True).stdout
    return {"mcpServers": json.loads(out)}


def files(secrets, profile, root):
    return [
        (os.path.join(".claude-plugin", "plugin.json"),
         dump({"name": NAME, "description": "Hooks and MCP servers written by claudefiles setup.sh"}), 0o644),
        (os.path.join("hooks", "hooks.json"), dump(hooks(profile, root)), 0o644),
        (".mcp.json", dump(servers(secrets, profile, root)), 0o600),
    ]


def preflight(d, planned):
    if not owned(d):
        raise Refused(f"{d} is not a claudefiles plugin")
    for sub in {os.path.dirname(rel) for rel, _, _ in planned if os.path.dirname(rel)}:
        path = os.path.join(d, sub)
        if os.path.islink(path) or (os.path.exists(path) and not os.path.isdir(path)):
            raise Refused(path)
    for rel, _, _ in planned:
        path = os.path.join(d, rel)
        if os.path.islink(path) or (os.path.exists(path) and not os.path.isfile(path)):
            raise Refused(path)


def sweep(d, planned):
    for sub in {""} | {os.path.dirname(rel) for rel, _, _ in planned}:
        base = os.path.join(d, sub)
        if os.path.islink(base) or not os.path.isdir(base):
            continue
        for name in os.listdir(base):
            path = os.path.join(base, name)
            if name.startswith(".tmp-") and not os.path.islink(path) and os.path.isfile(path):
                os.unlink(path)


def main():
    secrets, profile, root, d = sys.argv[1:5]
    try:
        planned = files(secrets, profile, root)
        preflight(d, planned)
        os.makedirs(d, exist_ok=True)
        os.chmod(d, 0o700)
        sweep(d, planned)
        for rel, text, mode in planned:
            if os.path.dirname(rel):
                subdir(d, os.path.dirname(rel))
            write(os.path.join(d, rel), text, mode)
    except (Refused, OSError, ValueError, subprocess.CalledProcessError) as e:
        sys.stderr.write(f"claudefiles plugin at {d} left untouched or unfinished: {e}\n")
        sys.exit(3)


main()
