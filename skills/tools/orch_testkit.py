import io
import json
import os
from contextlib import redirect_stderr, redirect_stdout
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'lib/py'))
FAKE = ROOT / 'skills/tools/lib/fakeclaude.py'

import orch
import orch_files as of


def git(cwd, *args):
    return subprocess.check_output(['git', '-C', str(cwd), '-c', 'user.name=t', '-c', 'user.email=t@t', *args],
                                   text=True, stderr=subprocess.DEVNULL).strip()


class Sandbox(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.base = Path(temp.name).resolve()
        self.fake = self.base / 'fake'
        self.fake.mkdir()
        self.config = self.base / 'config'
        self.config.mkdir()
        claude = self.base / 'bin' / 'claude'
        claude.parent.mkdir()
        claude.write_text(f'#!/usr/bin/env bash\nexec {sys.executable} {FAKE} {self.base}/store.json '
                          f'{self.base}/conf {self.fake} "$@"\n')
        claude.chmod(0o755)
        patcher = mock.patch.dict(os.environ, {'ORCH_CLAUDE': str(claude), 'CLAUDE_FAKE_STRICT': '1',
                                               'XDG_STATE_HOME': str(self.base / 'state'),
                                               'ORCH_LOCK_POLL': '0.05', 'CLAUDE_PID': '',
                                               'ORCH_CONFIG_DIR': str(self.config),
                                               'CLAUDE_CODE_SESSION_ID': ''})
        patcher.start()
        self.addCleanup(patcher.stop)
        origin = self.base / 'origin.git'
        subprocess.check_call(['git', 'init', '--quiet', '--bare', '--initial-branch=main', str(origin)])
        self.repo = self.base / 'main' / 'demo'
        self.repo.mkdir(parents=True)
        git(self.repo, 'init', '--quiet', '--initial-branch=main')
        (self.repo / 'README').write_text('demo\n')
        git(self.repo, 'add', 'README')
        git(self.repo, 'commit', '--quiet', '-m', 'init')
        git(self.repo, 'remote', 'add', 'origin', str(origin))
        git(self.repo, 'push', '--quiet', 'origin', 'main')
        self.project = self.base / 'orchestrator' / 'demo'
        (self.project / 'tasks').mkdir(parents=True)
        (self.project / 'project.md').write_text(
            f'---\nrepo: {self.repo}\ntracker: none\n---\n## Приёмка\nОткрой файл README.\n')

    def independent(self, path, branch):
        path.mkdir(parents=True)
        git(path, 'init', '--quiet', f'--initial-branch={branch}')
        (path / 'README').write_text('other\n')
        git(path, 'add', 'README')
        git(path, 'commit', '--quiet', '-m', 'other')

    def make_task(self, tid='STS-1', slug='add-thing', kind='feature', scenarios='## С1 файл\nREADME на месте.\n'):
        folder = self.project / 'tasks' / tid
        folder.mkdir()
        (folder / 'task.md').write_text(f'---\nid: {tid}\nslug: {slug}\nkind: {kind}\nareas: src\n---\n')
        (folder / 'scenarios.md').write_text(scenarios)
        return folder

    def orch(self, *args):
        out, err = io.StringIO(), io.StringIO()
        with redirect_stdout(out), redirect_stderr(err):
            code = orch.main([str(arg) for arg in args])
        self.last_out, self.last_err = out.getvalue(), err.getvalue()
        return code

    def output(self, *args):
        self.assertEqual(self.orch(*args), 0, self.last_err)
        return self.last_out

    def journal(self, name):
        path = self.fake / name
        if not path.exists():
            return []
        return [json.loads(line) for line in path.read_text().splitlines() if line.strip()]

    def launches(self):
        return self.journal('launches.jsonl')

    def prints(self):
        return self.journal('prints.jsonl')

    def calls(self):
        return self.journal('calls.jsonl')

    def sessions(self):
        path = self.fake / 'sessions.json'
        return json.loads(path.read_text())['sessions'] if path.exists() else []

    def edit_sessions(self, change):
        (self.fake / 'sessions.json').write_text(json.dumps({'sessions': change(self.sessions())}))

    def set_state(self, short, state, alive=True):
        def change(item):
            if item['id'] != short:
                return item
            item = dict(item, state=state)
            if not alive:
                item.pop('pid', None)
            return item
        self.edit_sessions(lambda items: [change(item) for item in items])

    def drop_session(self, short):
        self.edit_sessions(lambda items: [item for item in items if item['id'] != short])

    def task_fields(self, folder):
        return of.task(folder)[0]
