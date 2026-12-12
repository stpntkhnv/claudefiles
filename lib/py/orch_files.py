from contextlib import contextmanager
import fcntl
import json
import os
from pathlib import Path
import re
import tempfile
import time

PHASES = {
    'working': (),
    'waiting-owner': ('reason',),
    'waiting-ok': ('action',),
    'integrating': (),
    'pr-pending': ('pr',),
    'done': ('merged',),
    'failed': ('reason',),
}
OPTIONAL = ('tracker_pending', 'tested')
OWNER_REASONS = ('question', 'discuss')
PROJECT_DEFAULTS = {
    'main_branch': 'main',
    'mode': 'погнали',
    'max_executors': '2',
    'acceptance': 'before-merge',
    'merge': 'push',
    'accept_flags': '',
    'lock_stale_hours': '2',
}
PROJECT_CHOICES = {
    'tracker': ('linear', 'ado', 'none'),
    'mode': ('погнали', 'аккуратно'),
    'acceptance': ('before-merge', 'after-merge'),
    'merge': ('push', 'pr'),
}
TASK_ID = re.compile(r'[A-Za-z0-9][A-Za-z0-9-]*')
SLUG = re.compile(r'[a-z0-9][a-z0-9-]*')
SCENARIO = re.compile(r'^##[ \t]+([СC]\d+)\b', re.M)


class OrchError(Exception):
    pass


def state_dir():
    base = os.environ.get('XDG_STATE_HOME') or str(Path.home() / '.local/state')
    path = Path(base) / 'orch'
    path.mkdir(parents=True, exist_ok=True)
    return path


def read(path):
    try:
        return Path(path).read_text()
    except FileNotFoundError:
        raise OrchError(f'{path} not found') from None


def atomic_write(path, data, mode=None):
    path = Path(path)
    fd, temp = tempfile.mkstemp(dir=path.parent, prefix=f'.{path.name}.')
    try:
        with os.fdopen(fd, 'w') as handle:
            if mode is not None:
                os.fchmod(handle.fileno(), mode)
            handle.write(data)
        os.replace(temp, path)
    except BaseException:
        Path(temp).unlink(missing_ok=True)
        raise


def split_front(text):
    if not text.startswith('---\n'):
        return {}, text
    end = text.find('\n---\n', 3)
    if end < 0 and text.endswith('\n---'):
        end = len(text) - 4
    if end < 0:
        raise OrchError('front matter is not closed')
    fields = {}
    for line in text[4:end].splitlines():
        if not line.strip():
            continue
        key, sep, value = line.partition(':')
        if not sep or not key.strip():
            raise OrchError(f'bad front matter line: {line}')
        fields[key.strip()] = value.strip()
    return fields, text[end + 5:]


def join_front(fields, body):
    return '---\n' + ''.join(f'{key}: {value}\n' for key, value in fields.items()) + '---\n' + body


def section(body, title):
    match = re.search(rf'^##[ \t]+{re.escape(title)}[ \t]*\n(.*?)(?=^##[ \t]|\Z)', body, re.M | re.S)
    return match.group(1).strip() if match else ''


def locate(path):
    path = Path(path).expanduser().resolve()
    if (path / 'task.md').is_file():
        return path.parent.parent, path
    if (path / 'project.md').is_file():
        return path, None
    raise OrchError(f'{path} is neither a task folder nor a project folder')


def project(project_dir):
    fields, _ = split_front(read(Path(project_dir) / 'project.md'))
    for key in ('repo', 'tracker'):
        if not fields.get(key):
            raise OrchError(f'project.md has no {key}')
    merged = dict(PROJECT_DEFAULTS)
    merged.update({key: value for key, value in fields.items() if value})
    for key, choices in PROJECT_CHOICES.items():
        if merged[key] not in choices:
            raise OrchError(f"project.md {key} must be one of {', '.join(choices)}, not {merged[key]}")
    if not re.fullmatch(r'[0-9]+', merged['max_executors']) or int(merged['max_executors']) < 1:
        raise OrchError(f"project.md max_executors must be a positive integer, not {merged['max_executors']}")
    try:
        hours = float(merged['lock_stale_hours'])
    except ValueError:
        hours = 0.0
    if not 0 < hours < float('inf'):
        raise OrchError(f"project.md lock_stale_hours must be a positive number, not {merged['lock_stale_hours']}")
    merged['repo'] = str(Path(merged['repo']).expanduser().resolve())
    return merged


def repo_name(proj):
    return Path(proj['repo']).name


def task(task_dir):
    fields, body = split_front(read(Path(task_dir) / 'task.md'))
    for key in ('id', 'slug', 'kind'):
        if not fields.get(key):
            raise OrchError(f'task.md has no {key}')
    if not TASK_ID.fullmatch(fields['id']):
        raise OrchError(f"task.md id must be letters, digits and dashes: {fields['id']}")
    if not SLUG.fullmatch(fields['slug']):
        raise OrchError(f"task.md slug must be lowercase letters, digits and dashes: {fields['slug']}")
    if fields['kind'] not in ('feature', 'bugfix'):
        raise OrchError(f"task.md kind must be feature or bugfix, not {fields['kind']}")
    return fields, body


def write_task(task_dir, fields, body):
    atomic_write(Path(task_dir) / 'task.md', join_front(fields, body))


def names(proj, fields):
    repo = repo_name(proj)
    tid = fields['id'].lower()
    return {
        'repo': repo,
        'session': f'{repo}-{tid}',
        'branch': f"{fields['kind']}/{tid}-{fields['slug']}",
        'worktree': str(Path(proj['repo']).parent / f'{repo}-{tid}'),
        'orchestrator': f'orch-{repo}',
    }


def read_state(task_dir):
    path = Path(task_dir) / 'state.json'
    try:
        return json.loads(path.read_text())
    except FileNotFoundError:
        return None
    except ValueError:
        raise OrchError(f'{path} is not valid JSON') from None


@contextmanager
def state_lock(task_dir):
    with open(Path(task_dir) / '.state.lock', 'a') as handle:
        fcntl.flock(handle, fcntl.LOCK_EX)
        yield


def write_state(task_dir, phase, pairs, now=None):
    if phase != 'keep' and phase not in PHASES:
        raise OrchError(f"unknown phase {phase}: expected keep or one of {', '.join(PHASES)}")
    given = {}
    for pair in pairs:
        key, sep, value = pair.partition('=')
        if not sep or not key:
            raise OrchError(f'expected key=value, got {pair}')
        given[key] = value
    with state_lock(task_dir):
        previous = read_state(task_dir) or {}
        since = int(time.time() if now is None else now)
        if phase == 'keep':
            if previous.get('phase') not in PHASES:
                raise OrchError('keep needs a current phase: the task has no state yet')
            unknown = sorted(set(given) - set(OPTIONAL))
            if unknown:
                raise OrchError(f"keep changes only {', '.join(OPTIONAL)}, not {', '.join(unknown)}")
            phase, since = previous['phase'], previous.get('since', since)
            given = {**{key: previous.get(key, '') for key in PHASES[phase]}, **given}
        unknown = sorted(set(given) - set(PHASES[phase]) - set(OPTIONAL))
        if unknown:
            raise OrchError(f"phase {phase} does not take {', '.join(unknown)}")
        missing = [key for key in PHASES[phase] if not given.get(key)]
        if missing:
            raise OrchError(f"phase {phase} needs {', '.join(missing)}")
        if phase == 'waiting-owner' and given['reason'] not in OWNER_REASONS:
            raise OrchError(f"reason must be one of {', '.join(OWNER_REASONS)}")
        state = {'phase': phase, 'since': since}
        for key in OPTIONAL:
            value = given[key] if key in given else previous.get(key, '')
            if value:
                state[key] = value
        for key in PHASES[phase]:
            state[key] = given[key]
        atomic_write(Path(task_dir) / 'state.json', json.dumps(state, ensure_ascii=False, indent=2) + '\n')
    return state


def scenario_ids(text):
    ids = SCENARIO.findall(text)
    repeated = sorted({item for item in ids if ids.count(item) > 1})
    if repeated:
        raise OrchError(f"scenarios.md repeats ids: {', '.join(repeated)}")
    return ids
