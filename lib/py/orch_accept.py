import hashlib
import json
from pathlib import Path
import shlex
import subprocess
import tempfile

import orch_cli as oc
import orch_files as of

TIMEOUT = 1500
SCHEMA = {
    'type': 'object',
    'properties': {
        'results': {
            'type': 'array',
            'items': {
                'type': 'object',
                'properties': {
                    'id': {'type': 'string'},
                    'passed': {'type': 'boolean'},
                    'evidence': {'type': 'string'},
                },
                'required': ['id', 'passed', 'evidence'],
            },
        },
    },
    'required': ['results'],
}
SETTINGS = {'permissions': {'denyInsteadOfPrompting': True}}
PERMISSION_FLAGS = ('--permission-mode', '--dangerously-skip-permissions', '--allow-dangerously-skip-permissions',
                    '--settings', '--permission-prompt-tool', '--allowedTools', '--allowed-tools', '--disallowedTools',
                    '--disallowed-tools')


class Broken(Exception):
    pass


def template():
    here = Path(__file__).resolve().parent
    for candidate in (here / 'orch-acceptance.md', here.parents[1] / 'claude/skills/executor/acceptance.md'):
        if candidate.is_file():
            return candidate.read_text().strip()
    raise Broken('acceptance prompt not found')


def prompt(project_body, scenarios):
    how = of.section(project_body, 'Приёмка') or 'Рецепт проекта не описывает запуск приложения.'
    return '\n\n'.join([template(), '# Как запустить и проверить приложение', how, '# Сценарии', scenarios.strip()])


def verdict(stdout, ids):
    try:
        data = json.loads(stdout)
    except ValueError:
        raise Broken('claude output is not JSON') from None
    output = data.get('structured_output') if isinstance(data, dict) else None
    if not isinstance(output, dict) or data.get('is_error') or not isinstance(output.get('results'), list):
        raise Broken('claude output has no structured verdict')
    results = output['results']
    for item in results:
        if (not isinstance(item, dict) or not isinstance(item.get('id'), str)
                or not isinstance(item.get('passed'), bool) or not isinstance(item.get('evidence'), str)):
            raise Broken(f'malformed verdict item: {item!r}')
    seen = [item['id'] for item in results]
    missing = [item for item in ids if item not in seen]
    extra = sorted({item for item in seen if item not in ids})
    repeated = sorted({item for item in seen if seen.count(item) > 1})
    if missing or extra or repeated:
        raise Broken(f'verdict does not match the scenarios: missing {missing}, extra {extra}, repeated {repeated}')
    return results


def head(worktree):
    if not worktree or not Path(worktree).is_dir():
        return ''
    result = subprocess.run(['git', '-C', worktree, 'rev-parse', 'HEAD'], capture_output=True, text=True,
                            stdin=subprocess.DEVNULL)
    return result.stdout.strip() if result.returncode == 0 else ''


def accept(task_dir):
    task_dir = Path(task_dir)
    project_dir = task_dir.parent.parent
    proj = of.project(project_dir)
    fields, _ = of.task(task_dir)
    _, project_body = of.split_front(of.read(project_dir / 'project.md'))
    scenarios = of.read(task_dir / 'scenarios.md')
    number = 1 + len(list(task_dir.glob('accept-*.json')))
    record = {'run': number, 'commit': head(fields.get('worktree')),
              'scenarios_sha256': hashlib.sha256(scenarios.encode()).hexdigest(), 'results': [], 'error': None}
    try:
        ids = of.scenario_ids(scenarios)
        if not ids:
            raise Broken('scenarios.md has no scenarios')
        base = of.state_dir() / 'accept'
        base.mkdir(parents=True, exist_ok=True)
        run_dir = tempfile.mkdtemp(prefix=f"{fields['id']}-{number}-", dir=base)
        try:
            flags = shlex.split(proj['accept_flags'])
        except ValueError as error:
            raise Broken(f'accept_flags cannot be parsed: {error}') from None
        forbidden = [flag for flag in flags if flag.partition('=')[0] in PERMISSION_FLAGS]
        if forbidden:
            raise Broken(f"accept_flags may not change permissions: {', '.join(forbidden)}")
        args = ['-p', '--permission-mode', 'auto', '--settings', json.dumps(SETTINGS), '--output-format', 'json',
                '--json-schema', json.dumps(SCHEMA), *flags, '--', prompt(project_body, scenarios)]
        completed = oc.run(args, cwd=run_dir, timeout=TIMEOUT)
        if completed.returncode != 0:
            raise Broken(f'claude -p exited with {completed.returncode}: {completed.stderr.strip()[:500]}')
        record['results'] = verdict(completed.stdout, ids)
    except (Broken, of.OrchError) as error:
        record['error'] = str(error)
    of.atomic_write(task_dir / f'accept-{number}.json', json.dumps(record, ensure_ascii=False, indent=2) + '\n')
    if record['error']:
        return 2, f"acceptance run {number} broken: {record['error']}"
    failed = [item['id'] for item in record['results'] if item['passed'] is not True]
    if failed:
        return 1, f"acceptance run {number}: failed {', '.join(failed)}"
    return 0, f"acceptance run {number}: all {len(record['results'])} passed"
