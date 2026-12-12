#!/usr/bin/env python3
import json
import os
import unittest
from unittest import mock

from orch_testkit import Sandbox, git
import orch_accept

PASS = {'passed': True, 'evidence': 'ok'}


class AcceptTests(Sandbox):
    def verdict(self, results, is_error=False):
        path = self.base / 'print.json'
        data = {'type': 'result', 'subtype': 'success', 'is_error': is_error, 'result': 'done'}
        if results is not None:
            data['structured_output'] = {'results': results}
        path.write_text(json.dumps(data, ensure_ascii=False))
        return mock.patch.dict(os.environ, {'CLAUDE_FAKE_PRINT': str(path)})

    def two(self):
        return self.make_task(scenarios='## С1 запись\nнажать запись\n## С2 экспорт\nнажать экспорт\n')

    def record(self, task, number):
        return json.loads((task / f'accept-{number}.json').read_text())

    def test_all_passed(self):
        task = self.two()
        self.assertEqual(self.orch('start', task), 0, self.last_err)
        (task / 'spec.md').write_text('SPEC-MARKER')
        (task / 'ledger.md').write_text('LEDGER-MARKER')
        with self.verdict([dict(PASS, id='С1'), dict(PASS, id='С2')]):
            self.assertEqual(self.orch('accept', task), 0, self.last_err)
        self.assertIn('all 2 passed', self.last_out)
        record = self.record(task, 1)
        self.assertIsNone(record['error'])
        worktree = self.repo.parent / 'demo-sts-1'
        self.assertEqual(record['commit'], git(worktree, 'rev-parse', 'HEAD'))
        self.assertEqual(len(record['scenarios_sha256']), 64)
        call = self.prints()[-1]
        self.assertTrue(call['cwd'].startswith(str(self.base / 'state' / 'orch' / 'accept')))
        args = call['args']
        self.assertEqual(args[0], '-p')
        self.assertEqual(args[args.index('--output-format') + 1], 'json')
        self.assertEqual(args[args.index('--permission-mode') + 1], 'auto')
        self.assertIn('results', json.loads(args[args.index('--json-schema') + 1])['properties'])
        self.assertTrue(json.loads(args[args.index('--settings') + 1])['permissions']['denyInsteadOfPrompting'])
        self.assertEqual(args[-2], '--')
        self.assertEqual(args.count('--'), 1)
        prompt = args[-1]
        self.assertIn('Ты приёмщик.', prompt)
        self.assertIn('Открой файл README.', prompt)
        self.assertIn('## С2 экспорт', prompt)
        self.assertNotIn('SPEC-MARKER', prompt)
        self.assertNotIn('LEDGER-MARKER', prompt)

    def test_failed_scenario(self):
        task = self.two()
        with self.verdict([dict(PASS, id='С1'), {'id': 'С2', 'passed': False, 'evidence': 'нет кнопки'}]):
            self.assertEqual(self.orch('accept', task), 1)
        self.assertIn('failed С2', self.last_out)
        self.assertEqual(self.record(task, 1)['commit'], '')

    def test_broken_verdicts(self):
        task = self.two()
        cases = [
            [dict(PASS, id='С1')],
            [dict(PASS, id='С1'), dict(PASS, id='С2'), dict(PASS, id='С3')],
            [dict(PASS, id='С1'), dict(PASS, id='С1'), dict(PASS, id='С2')],
            [],
            None,
            [dict(PASS, id='С1'), {'id': 'С2', 'passed': 'false', 'evidence': 'x'}],
            [dict(PASS, id='С1'), {'id': 'С2', 'passed': True}],
            [dict(PASS, id='С1'), 'С2'],
        ]
        for number, results in enumerate(cases, start=1):
            with self.verdict(results):
                self.assertEqual(self.orch('accept', task), 2, results)
            self.assertIsNotNone(self.record(task, number)['error'])
        with self.verdict([dict(PASS, id='С1'), dict(PASS, id='С2')], is_error=True):
            self.assertEqual(self.orch('accept', task), 2)

    def test_empty_scenarios_do_not_run(self):
        task = self.make_task(scenarios='нет заголовков\n')
        self.assertEqual(self.orch('accept', task), 2)
        self.assertEqual(self.prints(), [])
        self.assertIn('no scenarios', self.record(task, 1)['error'])

    def test_claude_failure(self):
        task = self.two()
        with self.verdict([]), mock.patch.dict(os.environ, {'CLAUDE_FAKE_PRINT_RC': '1'}):
            self.assertEqual(self.orch('accept', task), 2)
        self.assertIn('exited with 1', self.record(task, 1)['error'])

    def test_accept_flags_pass_through(self):
        (self.project / 'project.md').write_text(
            f'---\nrepo: {self.repo}\ntracker: none\naccept_flags: --chrome --model opus\n---\n')
        task = self.two()
        with self.verdict([dict(PASS, id='С1'), dict(PASS, id='С2')]):
            self.assertEqual(self.orch('accept', task), 0, self.last_err)
        args = self.prints()[-1]['args']
        self.assertIn('--chrome', args)
        self.assertEqual(args[args.index('--model') + 1], 'opus')
        self.assertIn('Рецепт проекта не описывает запуск приложения.', args[-1])

    def test_accept_flags_may_not_touch_permissions(self):
        task = self.two()
        flags = ('--permission-mode bypassPermissions', '--permission-mode=bypassPermissions',
                 '--dangerously-skip-permissions', '--allow-dangerously-skip-permissions', '--settings {}',
                 '--settings={}', '--permission-prompt-tool x', '--allowedTools Bash', '--allowed-tools=Bash',
                 '--disallowedTools=Edit', '--disallowed-tools Edit')
        for number, flag in enumerate(flags, start=1):
            (self.project / 'project.md').write_text(
                f'---\nrepo: {self.repo}\ntracker: none\naccept_flags: --chrome {flag}\n---\n')
            with self.verdict([dict(PASS, id='С1'), dict(PASS, id='С2')]):
                self.assertEqual(self.orch('accept', task), 2, flag)
            self.assertIn('permissions', self.record(task, number)['error'], flag)
        self.assertEqual(self.prints(), [])

    def test_run_is_cut_after_25_minutes(self):
        task = self.two()
        seen = []
        real = orch_accept.oc.run

        def spy(args, cwd=None, timeout=120):
            seen.append(timeout)
            return real(args, cwd=cwd, timeout=timeout)
        with self.verdict([dict(PASS, id='С1'), dict(PASS, id='С2')]), mock.patch.object(orch_accept.oc, 'run', spy):
            self.assertEqual(self.orch('accept', task), 0, self.last_err)
        self.assertEqual(seen, [1500])

    def test_unreadable_accept_flags_are_broken(self):
        (self.project / 'project.md').write_text(
            f'---\nrepo: {self.repo}\ntracker: none\naccept_flags: --model "opus\n---\n')
        task = self.two()
        self.assertEqual(self.orch('accept', task), 2, self.last_err)
        self.assertIn('accept_flags', self.record(task, 1)['error'])
        self.assertEqual(self.prints(), [])


if __name__ == '__main__':
    unittest.main()
