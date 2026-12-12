#!/usr/bin/env python3
import fcntl
from pathlib import Path
import sys
import tempfile
import threading
import unittest

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'lib/py'))
import orch_files as of


class FrontTests(unittest.TestCase):
    def test_round_trip_keeps_body(self):
        text = '---\nid: STS-1\nareas: a, b\n---\n## Зачем\nтекст\n'
        fields, body = of.split_front(text)
        self.assertEqual(fields, {'id': 'STS-1', 'areas': 'a, b'})
        self.assertEqual(body, '## Зачем\nтекст\n')
        self.assertEqual(of.join_front(fields, body), text)

    def test_empty_front_matter(self):
        self.assertEqual(of.split_front('---\n---\nbody\n'), ({}, 'body\n'))

    def test_no_front_matter(self):
        self.assertEqual(of.split_front('plain\n'), ({}, 'plain\n'))

    def test_closing_line_at_the_end_of_the_text(self):
        self.assertEqual(of.split_front('---\nid: x\n---'), ({'id': 'x'}, ''))
        self.assertEqual(of.split_front('---\n---'), ({}, ''))

    def test_unclosed_front_matter_fails(self):
        with self.assertRaises(of.OrchError):
            of.split_front('---\nid: x\n')

    def test_line_without_colon_fails(self):
        with self.assertRaises(of.OrchError):
            of.split_front('---\nnonsense\n---\n')

    def test_section(self):
        body = '## Гейт\n./gate.sh\n\n## Приёмка\nОткрой http://localhost\n### шаги\nкликни\n## Особые правила\nнет\n'
        self.assertEqual(of.section(body, 'Приёмка'), 'Открой http://localhost\n### шаги\nкликни')
        self.assertEqual(of.section(body, 'Нет такого'), '')


class Folder(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.base = Path(temp.name).resolve()
        self.project = self.base / 'orchestrator' / 'demo'
        self.task_dir = self.project / 'tasks' / 'STS-7'
        self.task_dir.mkdir(parents=True)
        (self.project / 'project.md').write_text(
            f'---\nrepo: {self.base}/main/demo\ntracker: none\nmax_executors: 3\naccept_flags:\n---\n')
        (self.task_dir / 'task.md').write_text('---\nid: STS-7\nslug: fix-export\nkind: bugfix\n---\n')


class FolderTests(Folder):
    def test_project_defaults_and_overrides(self):
        proj = of.project(self.project)
        self.assertEqual(proj['repo'], str(self.base / 'main' / 'demo'))
        self.assertEqual(proj['max_executors'], '3')
        self.assertEqual(proj['acceptance'], 'before-merge')
        self.assertEqual(proj['merge'], 'push')
        self.assertEqual(proj['accept_flags'], '')
        self.assertEqual(proj['mode'], 'погнали')
        self.assertEqual(proj['lock_stale_hours'], '2')
        self.assertEqual(of.repo_name(proj), 'demo')

    def test_project_validation(self):
        for header in ('tracker: none', f'repo: {self.base}', f'repo: {self.base}\ntracker: jira',
                       f'repo: {self.base}\ntracker: none\nmode: быстро',
                       f'repo: {self.base}\ntracker: none\nmerge: rebase',
                       f'repo: {self.base}\ntracker: none\nacceptance: never'):
            (self.project / 'project.md').write_text(f'---\n{header}\n---\n')
            with self.assertRaises(of.OrchError, msg=header):
                of.project(self.project)

    def test_numbers_in_the_recipe(self):
        for header in ('max_executors: 0', 'max_executors: -1', 'max_executors: two', 'max_executors: 1.5',
                       'lock_stale_hours: 0', 'lock_stale_hours: -2', 'lock_stale_hours: soon',
                       'lock_stale_hours: nan', 'lock_stale_hours: inf'):
            (self.project / 'project.md').write_text(f'---\nrepo: {self.base}\ntracker: none\n{header}\n---\n')
            with self.assertRaises(of.OrchError, msg=header):
                of.project(self.project)
        (self.project / 'project.md').write_text(
            f'---\nrepo: {self.base}\ntracker: none\nmax_executors: 4\nlock_stale_hours: 0.5\n---\n')
        proj = of.project(self.project)
        self.assertEqual((proj['max_executors'], proj['lock_stale_hours']), ('4', '0.5'))

    def test_locate(self):
        self.assertEqual(of.locate(self.task_dir), (self.project, self.task_dir))
        self.assertEqual(of.locate(self.project), (self.project, None))
        with self.assertRaises(of.OrchError):
            of.locate(self.base)

    def test_names(self):
        fields, _ = of.task(self.task_dir)
        self.assertEqual(of.names(of.project(self.project), fields), {
            'repo': 'demo',
            'session': 'demo-sts-7',
            'branch': 'bugfix/sts-7-fix-export',
            'worktree': str(self.base / 'main' / 'demo-sts-7'),
            'orchestrator': 'orch-demo',
        })

    def test_task_validation(self):
        for header in ('id: STS-7\nslug: x\nkind: chore', 'id: STS-7\nslug: Bad Slug\nkind: feature',
                       'slug: x\nkind: feature', 'id: STS 7\nslug: x\nkind: feature'):
            (self.task_dir / 'task.md').write_text(f'---\n{header}\n---\n')
            with self.assertRaises(of.OrchError, msg=header):
                of.task(self.task_dir)

    def test_write_task_keeps_body(self):
        (self.task_dir / 'task.md').write_text('---\nid: STS-7\nslug: fix-export\nkind: bugfix\n---\n## Зачем\nпотому\n')
        fields, body = of.task(self.task_dir)
        fields['session'] = 'abc'
        of.write_task(self.task_dir, fields, body)
        text = (self.task_dir / 'task.md').read_text()
        self.assertIn('session: abc\n', text)
        self.assertTrue(text.endswith('---\n## Зачем\nпотому\n'))
        self.assertEqual(sorted(p.name for p in self.task_dir.iterdir()), ['task.md'])


class StateTests(Folder):
    def test_phases_and_required_fields(self):
        of.write_state(self.task_dir, 'working', [], now=100)
        self.assertEqual(of.read_state(self.task_dir), {'phase': 'working', 'since': 100})
        state = of.write_state(self.task_dir, 'pr-pending', ['pr=42'], now=200)
        self.assertEqual(state, {'phase': 'pr-pending', 'since': 200, 'pr': '42'})
        self.assertEqual(of.read_state(self.task_dir), state)

    def test_rejects_bad_input(self):
        cases = (('sleeping', []), ('done', []), ('working', ['pr=1']), ('waiting-owner', ['reason=coffee']),
                 ('failed', ['reason']), ('waiting-ok', ['action=']))
        for phase, pairs in cases:
            with self.assertRaises(of.OrchError, msg=phase):
                of.write_state(self.task_dir, phase, pairs)
        self.assertIsNone(of.read_state(self.task_dir))

    def test_optional_fields_carry_until_cleared(self):
        of.write_state(self.task_dir, 'working', ['tracker_pending=In Review'], now=1)
        of.write_state(self.task_dir, 'integrating', ['tested=abc123'], now=2)
        self.assertEqual(of.read_state(self.task_dir), {'phase': 'integrating', 'since': 2,
                                                        'tracker_pending': 'In Review', 'tested': 'abc123'})
        of.write_state(self.task_dir, 'done', ['merged=def456', 'tracker_pending='], now=3)
        self.assertEqual(of.read_state(self.task_dir), {'phase': 'done', 'since': 3, 'tested': 'abc123',
                                                        'merged': 'def456'})

    def test_keep_changes_only_optional_fields(self):
        of.write_state(self.task_dir, 'done', ['merged=x', 'tracker_pending=Done'], now=5)
        self.assertEqual(of.write_state(self.task_dir, 'keep', ['tracker_pending='], now=9),
                         {'phase': 'done', 'since': 5, 'merged': 'x'})
        of.write_state(self.task_dir, 'pr-pending', ['pr=42'], now=10)
        of.write_state(self.task_dir, 'keep', ['tracker_pending=In Review', 'tested=abc'], now=11)
        self.assertEqual(of.read_state(self.task_dir), {'phase': 'pr-pending', 'since': 10, 'pr': '42',
                                                        'tracker_pending': 'In Review', 'tested': 'abc'})
        of.write_state(self.task_dir, 'waiting-owner', ['reason=question'], now=12)
        self.assertEqual(of.write_state(self.task_dir, 'keep', [])['reason'], 'question')

    def test_keep_needs_a_state_and_takes_no_phase_fields(self):
        with self.assertRaises(of.OrchError):
            of.write_state(self.task_dir, 'keep', ['tracker_pending='])
        self.assertIsNone(of.read_state(self.task_dir))
        of.write_state(self.task_dir, 'done', ['merged=x'], now=5)
        with self.assertRaises(of.OrchError):
            of.write_state(self.task_dir, 'keep', ['merged=y'])
        self.assertEqual(of.read_state(self.task_dir)['merged'], 'x')

    def test_writers_wait_for_each_other(self):
        of.write_state(self.task_dir, 'working', [], now=1)
        with open(self.task_dir / '.state.lock', 'a') as handle:
            fcntl.flock(handle, fcntl.LOCK_EX)
            writer = threading.Thread(target=of.write_state, args=(self.task_dir, 'keep', ['tested=abc']))
            writer.start()
            writer.join(0.3)
            self.assertTrue(writer.is_alive())
            self.assertNotIn('tested', of.read_state(self.task_dir))
        writer.join(5)
        self.assertEqual(of.read_state(self.task_dir)['tested'], 'abc')

    def test_broken_state_file_fails(self):
        (self.task_dir / 'state.json').write_text('{')
        with self.assertRaises(of.OrchError):
            of.read_state(self.task_dir)


class ScenarioTests(unittest.TestCase):
    def test_ids(self):
        text = '# Сценарии\n## С1 запись\nнажать\n### детали\n## С2 экспорт\nтекст\n'
        self.assertEqual(of.scenario_ids(text), ['С1', 'С2'])

    def test_only_numbered_headings_are_scenarios(self):
        text = '## Зачем\nпотому\n## Готово когда\nготово\n## С1 запись\nнажать\n## C2 latin\nтекст\n## С3\n'
        self.assertEqual(of.scenario_ids(text), ['С1', 'C2', 'С3'])
        self.assertEqual(of.scenario_ids('## Сценарии\n## С1x\n'), [])

    def test_repeated_id_fails(self):
        with self.assertRaises(of.OrchError):
            of.scenario_ids('## С1 a\n## С1 b\n')


if __name__ == '__main__':
    unittest.main()
