import json
import os
import re
import subprocess
import time

from orch_files import OrchError

BACKGROUNDED = re.compile(r'backgrounded\s+·\s+([0-9a-f]+)')


def binary():
    return os.environ.get('ORCH_CLAUDE', 'claude-super')


def run(args, cwd=None, timeout=120):
    try:
        return subprocess.run([binary(), *args], cwd=cwd, stdin=subprocess.DEVNULL, capture_output=True, text=True,
                              timeout=timeout)
    except subprocess.TimeoutExpired:
        raise OrchError(f"claude {' '.join(args[:2])} timed out after {timeout}s") from None
    except FileNotFoundError:
        raise OrchError(f'{binary()} not found') from None


def agents():
    result = run(['agents', '--json', '--all'], timeout=60)
    if result.returncode != 0:
        raise OrchError(f'claude agents failed: {result.stderr.strip()}')
    try:
        return json.loads(result.stdout or '[]')
    except ValueError:
        raise OrchError('claude agents printed something that is not JSON') from None


def find(listing, name=None, sid=None):
    for entry in listing:
        if name is not None and entry.get('name') == name:
            return entry
        if sid and sid in (entry.get('id'), entry.get('sessionId')):
            return entry
    return None


def state_of(entry):
    if entry is None:
        return 'missing'
    state = entry.get('state') or entry.get('status') or 'unknown'
    if not entry.get('pid') and state in ('working', 'blocked'):
        return 'stopped'
    return state


def background(args, cwd):
    result = run(['--bg', *args], cwd=cwd, timeout=120)
    text = result.stdout + result.stderr
    match = BACKGROUNDED.search(text)
    if result.returncode != 0 or not match:
        raise OrchError(f'background launch failed: {text.strip()}')
    return match.group(1)


def session_uuid(short_id, attempts=10, pause=1.0):
    for _ in range(attempts):
        entry = find(agents(), sid=short_id)
        if entry and entry.get('sessionId'):
            return entry['sessionId']
        time.sleep(pause)
    raise OrchError(f'session {short_id} is not listed by claude agents')


def forget(short_id):
    for command in ('stop', 'rm'):
        run([command, short_id], timeout=60)
    if find(agents(), sid=short_id):
        raise OrchError(f'could not remove session {short_id}: stop and remove it by hand, then resume')


def executor_settings(task_dir):
    return json.dumps({'permissions': {
        'denyInsteadOfPrompting': True,
        'deny': [f'Edit(/{task_dir}/task.md)', f'Edit(/{task_dir}/scenarios.md)'],
    }})
