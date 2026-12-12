import argparse
import json
from pathlib import Path
import subprocess
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))

import orch_cli as oc
import orch_files as of


def git(cwd, *args):
    result = subprocess.run(['git', '-C', str(cwd), *args], capture_output=True, text=True,
                            stdin=subprocess.DEVNULL)
    if result.returncode != 0:
        raise of.OrchError(f"git {' '.join(args)} failed: {result.stderr.strip()}")
    return result.stdout.strip()


def branch_exists(repo, branch):
    return subprocess.run(['git', '-C', repo, 'rev-parse', '--verify', '--quiet', f'refs/heads/{branch}'],
                          capture_output=True, stdin=subprocess.DEVNULL).returncode == 0


def ensure_worktree(proj, names):
    repo, path, branch, main = proj['repo'], Path(names['worktree']), names['branch'], proj['main_branch']
    git(repo, 'fetch', '--quiet', 'origin', main)
    if path.exists():
        current = git(path, 'rev-parse', '--abbrev-ref', 'HEAD')
        if current != branch:
            raise of.OrchError(f'{path} is on {current}, not {branch}')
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
        short = oc.background(['--name', names['session'], '--permission-mode', 'auto',
                               '--settings', oc.executor_settings(task_dir),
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
    if oc.state_of(oc.find(listing, sid=fields['session_uuid'])) == 'working':
        raise of.OrchError(f"session {fields['session']} is working: message it or wait")
    oc.forget(fields['session'])
    short = oc.background(['--resume', fields['session_uuid'], '--name', names['session'], '--permission-mode',
                           'auto', '--settings', oc.executor_settings(task_dir), args.text], cwd=worktree)
    if short != fields['session']:
        fields.update(session=short, session_uuid=oc.session_uuid(short))
        of.write_task(task_dir, fields, body)
    print(short)
    return 0


def cmd_state(args):
    _, task_dir = task_folder(args.task)
    print(of.write_state(task_dir, args.phase, args.pairs)['phase'])
    return 0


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
    return root


COMMANDS = {'start': cmd_start, 'resume': cmd_resume, 'state': cmd_state}


def main(argv=None):
    args = parser().parse_args(argv)
    try:
        return COMMANDS[args.command](args)
    except of.OrchError as error:
        print(f'orch: {error}', file=sys.stderr)
        return 2


if __name__ == '__main__':
    sys.exit(main())
