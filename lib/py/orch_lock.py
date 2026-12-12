from contextlib import contextmanager
import fcntl
import json
import os
from pathlib import Path
import time

from orch_files import OrchError, atomic_write, state_dir


def lease_path(repo):
    return state_dir() / f'{repo}.lease'


@contextmanager
def guarded(repo):
    with open(state_dir() / f'{repo}.lock', 'a') as handle:
        fcntl.flock(handle, fcntl.LOCK_EX)
        yield lease_path(repo)


def start_time(pid):
    try:
        data = Path(f'/proc/{int(pid)}/stat').read_text()
    except (OSError, ValueError, TypeError):
        return None
    return data.rsplit(')', 1)[1].split()[19]


def current_holder():
    pid = os.environ.get('CLAUDE_PID', '')
    if not pid:
        raise OrchError('CLAUDE_PID is not set: run orch lock from a Claude session')
    started = start_time(pid)
    if started is None:
        raise OrchError(f'process {pid} from CLAUDE_PID does not exist')
    return {'pid': int(pid), 'started': started, 'session': os.environ.get('CLAUDE_CODE_SESSION_ID', '')}


def load(path):
    try:
        return json.loads(Path(path).read_text())
    except FileNotFoundError:
        return None


def save(path, data):
    atomic_write(path, json.dumps(data, indent=2) + '\n')


def alive(lease):
    return lease.get('pid') is not None and start_time(lease['pid']) == lease.get('started')


def held(lease, session_state):
    if alive(lease):
        return True
    return bool(lease.get('session')) and session_state is not None and session_state(lease['session']) == 'working'


def same(lease, holder):
    if lease.get('session') and holder.get('session'):
        return lease['session'] == holder['session']
    return lease.get('pid') == holder['pid'] and lease.get('started') == holder['started']


def marker(lease):
    return {'pid': None, 'task': lease.get('task'), 'since': int(time.time()), 'dirty': True}


def acquire(repo, task, wait_minutes, poll=15.0, session_state=None):
    holder = current_holder()
    deadline = time.monotonic() + float(wait_minutes) * 60
    while True:
        with guarded(repo) as path:
            lease = load(path)
            if lease is not None and lease.get('pid') is not None and same(lease, holder):
                if alive(lease):
                    return 0, 'already held by this session'
                save(path, {**lease, 'pid': holder['pid'], 'started': holder['started'], 'dirty': False})
                return 3, 'held by this session before a restart: run the recipe restore to main first'
            if lease is None or not held(lease, session_state):
                save(path, {**holder, 'task': task, 'since': int(time.time()), 'dirty': False})
                if lease is None:
                    return 0, 'acquired'
                return 3, 'acquired: run the recipe restore to main first'
            other = lease
        if time.monotonic() >= deadline:
            return 1, f"held by task {other.get('task')} (pid {other.get('pid')})"
        time.sleep(poll)


def release(repo, dirty=False, force=False, session_state=None):
    with guarded(repo) as path:
        lease = load(path)
        if lease is None or lease.get('pid') is None:
            return 0, 'not held'
        if not force:
            if not same(lease, current_holder()):
                return 1, f"held by task {lease.get('task')}, not by this session"
            if dirty:
                save(path, marker(lease))
            else:
                path.unlink()
            return 0, 'released'
        state = session_state(lease.get('session', '')) if session_state else 'unknown'
        if alive(lease) and state == 'working':
            return 1, 'holder is alive and working: not forcing'
        save(path, marker(lease))
        return 0, 'forced: the next holder restores the environment'


def describe(repo, stale_hours, session_state):
    lease = load(lease_path(repo))
    if lease is None:
        return 'lock: free'
    if lease.get('pid') is None:
        return f"lock: free dirty task={lease.get('task')}"
    age = int((time.time() - lease.get('since', 0)) / 60)
    flags = []
    if not held(lease, session_state):
        flags.append('holder-dead')
    elif lease.get('session') and session_state(lease['session']) != 'working':
        flags.append('holder-stopped')
    if age > float(stale_hours) * 60:
        flags.append('stale')
    return f"lock: held task={lease.get('task')} pid={lease['pid']} age={age}m flags={','.join(flags) or '-'}"
