import argparse
import json
import os
from pathlib import Path
import subprocess
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))

import orch_accept
import orch_cli as oc
import orch_files as of
import orch_lock as ol


def git(cwd, *args):
    result = subprocess.run(['git', '-C', str(cwd), *args], capture_output=True, text=True,
                            stdin=subprocess.DEVNULL)
    if result.returncode != 0:
        raise of.OrchError(f"git {' '.join(args)} failed: {result.stderr.strip()}")
    return result.stdout.strip()


def branch_exists(repo, branch):
    return subprocess.run(['git', '-C', repo, 'rev-parse', '--verify', '--quiet', f'refs/heads/{branch}'],
                          capture_output=True, stdin=subprocess.DEVNULL).returncode == 0


def common_dir(path):
    return os.path.realpath(git(path, 'rev-parse', '--path-format=absolute', '--git-common-dir'))


def rebasing_branch(path):
    for name in ('rebase-merge', 'rebase-apply'):
        head = Path(git(path, 'rev-parse', '--path-format=absolute', '--git-path', f'{name}/head-name'))
        if head.is_file():
            return head.read_text().strip().removeprefix('refs/heads/')
    return None


def check_worktree(repo, path, branch):
    expected = common_dir(repo)
    try:
        actual = common_dir(path)
    except of.OrchError:
        actual = None
    if actual != expected:
        raise of.OrchError(f'{path} is not a worktree of {repo}')
    current = git(path, 'rev-parse', '--abbrev-ref', 'HEAD')
    if current == 'HEAD':
        current = rebasing_branch(path) or current
    if current != branch:
        raise of.OrchError(f'{path} is on {current}, not {branch}')


def ensure_worktree(proj, names):
    repo, path, branch, main = proj['repo'], Path(names['worktree']), names['branch'], proj['main_branch']
    git(repo, 'fetch', '--quiet', 'origin', main)
    if path.exists():
        check_worktree(repo, path, branch)
        return
    if branch_exists(repo, branch):
        git(repo, 'worktree', 'add', '--quiet', str(path), branch)
    else:
        git(repo, 'worktree', 'add', '--quiet', '-b', branch, str(path), f'origin/{main}')


def task_folder(path):
    project_dir, task_dir = of.locate(path)
    if task_dir is None:
        raise of.OrchError(f'{path} is not a task folder')
    return project_dir, task_dir


def launch_prompt(task_dir, names, proj, start):
    return (f"Use the executor skill. Task folder: {task_dir}. Orchestrator session: {names['orchestrator']}. "
            f"Mode: {proj['mode']}. Start: {start}.")


def executor_options(task_dir, names):
    return ['--name', names['session'], '--permission-mode', 'auto', '--settings', oc.executor_settings(task_dir),
            '--add-dir', str(task_dir)]


def cmd_start(args):
    project_dir, task_dir = task_folder(args.task)
    proj = of.project(project_dir)
    fields, body = of.task(task_dir)
    names = of.names(proj, fields)
    if oc.find(oc.agents(), name=names['session']):
        raise of.OrchError(f"session {names['session']} already exists: use orch resume")
    ensure_worktree(proj, names)
    previous = of.read_state(task_dir)
    if args.discuss:
        of.write_state(task_dir, 'waiting-owner', ['reason=discuss'])
    else:
        of.write_state(task_dir, 'working', [])
    try:
        oc.trust(names['worktree'])
        short = oc.background([*executor_options(task_dir, names), '--',
                               launch_prompt(task_dir, names, proj, 'discuss' if args.discuss else 'auto')],
                              cwd=names['worktree'])
    except of.OrchError:
        if previous is None:
            (task_dir / 'state.json').unlink(missing_ok=True)
        else:
            of.atomic_write(task_dir / 'state.json', json.dumps(previous, ensure_ascii=False, indent=2) + '\n')
        raise
    fields.update(session=short, session_uuid=oc.session_uuid(short), worktree=names['worktree'],
                  branch=names['branch'])
    of.write_task(task_dir, fields, body)
    print(short)
    return 0


def cmd_resume(args):
    project_dir, task_dir = task_folder(args.task)
    proj = of.project(project_dir)
    fields, body = of.task(task_dir)
    names = of.names(proj, fields)
    listing = oc.agents()
    if not fields.get('session_uuid'):
        entry = oc.find(listing, name=names['session'])
        if entry is None or not entry.get('sessionId'):
            raise of.OrchError('the task has no session yet: use orch start')
        fields.update(session=entry['id'], session_uuid=entry['sessionId'], worktree=names['worktree'],
                      branch=names['branch'])
        of.write_task(task_dir, fields, body)
    worktree = fields.get('worktree', '')
    if not worktree or not Path(worktree).is_dir():
        raise of.OrchError(f'worktree {worktree} is missing')
    check_worktree(proj['repo'], worktree, fields.get('branch') or names['branch'])
    if oc.state_of(oc.find(listing, sid=fields['session_uuid'])) == 'working':
        raise of.OrchError(f"session {fields['session']} is working: message it or wait")
    oc.trust(worktree)
    oc.forget(fields['session'])
    short = oc.background(['--resume', fields['session_uuid'], *executor_options(task_dir, names), '--', args.text],
                          cwd=worktree)
    if short != fields['session']:
        fields.update(session=short, session_uuid=oc.session_uuid(short))
        of.write_task(task_dir, fields, body)
    print(short)
    return 0


def cmd_state(args):
    _, task_dir = task_folder(args.task)
    print(of.write_state(task_dir, args.phase, args.pairs)['phase'])
    return 0


ACTIVE = ('working', 'integrating')
SETTLED = ('done', 'failed')
ENDED = ('done', 'failed', 'stopped')


def task_flags(phase, session, fields, state, lock_task):
    found = []
    if phase in ACTIVE and session in ENDED:
        found.append('stopped')
    if phase not in SETTLED and phase != 'new' and session in ('missing', '-'):
        found.append('vanished')
    if session == 'blocked' and phase in ACTIVE:
        found.append('blocked')
    if phase == 'pr-pending':
        found.append('check-pr')
    if (phase == 'done' and session != 'working' and lock_task != fields['id'] and fields.get('worktree')
            and Path(fields['worktree']).exists()):
        found.append('cleanup')
    if state.get('tracker_pending'):
        found.append('tracker-pending')
    return found


def session_lookup(listing):
    return lambda sid: oc.state_of(oc.find(listing, sid=sid))


def live_lookup(sid):
    return oc.state_of(oc.find(oc.agents(), sid=sid))


def task_session(listing, proj, fields):
    sid = fields.get('session_uuid') or fields.get('session')
    if sid:
        return oc.state_of(oc.find(listing, sid=sid))
    entry = oc.find(listing, name=of.names(proj, fields)['session'])
    return oc.state_of(entry) if entry else '-'


def cmd_status(args):
    project_dir, _ = of.locate(args.project)
    proj = of.project(project_dir)
    repo = of.repo_name(proj)
    listing = oc.agents()
    lease = ol.load(ol.lease_path(repo)) or {}
    lock_task = lease.get('task') if lease.get('pid') is not None else None
    tasks = project_dir / 'tasks'
    folders = sorted(p for p in tasks.iterdir() if (p / 'task.md').is_file()) if tasks.is_dir() else []
    for task_dir in folders:
        try:
            fields, _ = of.task(task_dir)
            state = of.read_state(task_dir) or {}
        except of.OrchError as error:
            print(f'{task_dir.name} error={error}')
            continue
        phase = state.get('phase', 'new')
        session = task_session(listing, proj, fields)
        flags = task_flags(phase, session, fields, state, lock_task)
        print(f"{fields['id']} phase={phase} session={session} flags={','.join(flags) or '-'}")
    print(ol.describe(repo, proj['lock_stale_hours'], session_lookup(listing)))
    return 0


def cmd_lock(args):
    project_dir, task_dir = of.locate(args.path)
    proj = of.project(project_dir)
    repo = of.repo_name(proj)
    if args.action == 'status':
        print(ol.describe(repo, proj['lock_stale_hours'], session_lookup(oc.agents())))
        return 0
    if args.action == 'acquire':
        if task_dir is None:
            raise of.OrchError('orch lock acquire needs a task folder')
        fields, _ = of.task(task_dir)
        code, message = ol.acquire(repo, fields['id'], args.wait, poll=float(os.environ.get('ORCH_LOCK_POLL', '15')),
                                   session_state=live_lookup)
    else:
        lookup = session_lookup(oc.agents()) if args.force else None
        code, message = ol.release(repo, dirty=args.dirty, force=args.force, session_state=lookup)
    print(message)
    return code


def cmd_accept(args):
    _, task_dir = task_folder(args.task)
    code, message = orch_accept.accept(task_dir)
    print(message)
    return code


def parser():
    root = argparse.ArgumentParser(prog='orch')
    sub = root.add_subparsers(dest='command', required=True)
    start = sub.add_parser('start')
    start.add_argument('task')
    start.add_argument('--discuss', action='store_true')
    resume = sub.add_parser('resume')
    resume.add_argument('task')
    resume.add_argument('text')
    state = sub.add_parser('state')
    state.add_argument('task')
    state.add_argument('phase')
    state.add_argument('pairs', nargs='*')
    status = sub.add_parser('status')
    status.add_argument('project')
    lock = sub.add_parser('lock')
    lock.add_argument('action', choices=('acquire', 'release', 'status'))
    lock.add_argument('path')
    lock.add_argument('--wait', type=float, default=60)
    lock.add_argument('--dirty', action='store_true')
    lock.add_argument('--force', action='store_true')
    accept = sub.add_parser('accept')
    accept.add_argument('task')
    return root


COMMANDS = {'start': cmd_start, 'resume': cmd_resume, 'state': cmd_state, 'status': cmd_status, 'lock': cmd_lock,
            'accept': cmd_accept}


def main(argv=None):
    args = parser().parse_args(argv)
    try:
        return COMMANDS[args.command](args)
    except of.OrchError as error:
        print(f'orch: {error}', file=sys.stderr)
        return 2


if __name__ == '__main__':
    sys.exit(main())
