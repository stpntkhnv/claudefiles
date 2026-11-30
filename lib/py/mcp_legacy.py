import json
import sys


def load(path):
    with open(path) as f:
        return json.load(f)


cmd = sys.argv[1]
if cmd == "names":
    try:
        data = load(sys.argv[2])
    except (OSError, ValueError):
        sys.exit(2)
    if not isinstance(data, dict):
        sys.exit(2)
    print("\n".join(data.keys()))
elif cmd == "present":
    try:
        data = load(sys.argv[2])
    except FileNotFoundError:
        data = {}
    except (OSError, ValueError):
        sys.exit(2)
    if not isinstance(data, dict):
        sys.exit(2)
    servers = data.get("mcpServers")
    if servers is None:
        servers = {}
    if not isinstance(servers, dict):
        sys.exit(2)
    print("\n".join(n for n in sys.argv[3:] if n in servers))
