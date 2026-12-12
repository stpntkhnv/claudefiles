#!/usr/bin/env python3
import json
import os
import unittest
from unittest import mock

from orch_testkit import Sandbox, git


class StartTests(Sandbox):
    def test_start_creates_worktree_and_launches_executor(self):
        task = self.make_task()
        self.assertEqual(self.orch('start', task), 0, self.last_err)
        worktree = self.repo.parent / 'demo-sts-1'
        self.assertEqual(git(worktree, 'rev-parse', '--abbrev-ref', 'HEAD'), 'feature/sts-1-add-thing')
        launch = self.launches()[-1]
        self.assertEqual(launch['cwd'], str(worktree))
        args = launch['args']
        self.assertEqual(args[args.index('--name') + 1], 'demo-sts-1')
        self.assertEqual(args[args.index('--permission-mode') + 1], 'auto')
        permissions = json.loads(args[args.index('--settings') + 1])['permissions']
        self.assertTrue(permissions['denyInsteadOfPrompting'])
        self.assertEqual(permissions['deny'], [f'Edit(/{task}/task.md)', f'Edit(/{task}/scenarios.md)'])
        self.assertIn(f'Task folder: {task}.', args[-1])
        self.assertIn('Orchestrator session: orch-demo.', args[-1])
        self.assertIn('Mode: погнали.', args[-1])
        self.assertIn('Start: auto.', args[-1])
        fields = self.task_fields(task)
        session = self.sessions()[-1]
        self.assertEqual((fields['session'], fields['session_uuid']), (session['id'], session['sessionId']))
        self.assertEqual((fields['branch'], fields['worktree']), ('feature/sts-1-add-thing', str(worktree)))
        self.assertEqual(self.last_out.strip(), session['id'])
        self.assertEqual(json.loads((task / 'state.json').read_text())['phase'], 'working')

    def test_discuss_start(self):
        task = self.make_task()
        self.assertEqual(self.orch('start', task, '--discuss'), 0, self.last_err)
        self.assertIn('Start: discuss.', self.launches()[-1]['args'][-1])
        state = json.loads((task / 'state.json').read_text())
        self.assertEqual((state['phase'], state['reason']), ('waiting-owner', 'discuss'))

    def test_bugfix_branch(self):
        task = self.make_task('STS-2', 'fix-crash', 'bugfix')
        self.assertEqual(self.orch('start', task), 0, self.last_err)
        self.assertEqual(self.task_fields(task)['branch'], 'bugfix/sts-2-fix-crash')

    def test_refuses_existing_session_even_if_unrecorded(self):
        task = self.make_task()
        self.orch('start', task)
        (task / 'task.md').write_text('---\nid: STS-1\nslug: add-thing\nkind: feature\n---\n')
        self.assertEqual(self.orch('start', task), 2)
        self.assertIn('already exists', self.last_err)
        self.assertEqual(len(self.launches()), 1)

    def test_reuses_own_worktree_and_rejects_foreign_branch(self):
        task = self.make_task()
        git(self.repo, 'worktree', 'add', '--quiet', '-b', 'feature/sts-1-add-thing',
            str(self.repo.parent / 'demo-sts-1'), 'origin/main')
        self.assertEqual(self.orch('start', task), 0, self.last_err)
        other = self.make_task('STS-2', 'other')
        git(self.repo, 'worktree', 'add', '--quiet', '-b', 'feature/elsewhere', str(self.repo.parent / 'demo-sts-2'),
            'origin/main')
        self.assertEqual(self.orch('start', other), 2)
        self.assertIn('not feature/sts-2-other', self.last_err)

    def test_reuses_existing_branch_without_worktree(self):
        task = self.make_task()
        git(self.repo, 'branch', 'feature/sts-1-add-thing', 'origin/main')
        self.assertEqual(self.orch('start', task), 0, self.last_err)

    def test_failed_launch_leaves_no_state(self):
        task = self.make_task()
        with mock.patch.dict(os.environ, {'CLAUDE_FAKE_BG_FAIL': '1'}):
            self.assertEqual(self.orch('start', task), 2)
        self.assertIn('Workspace not trusted', self.last_err)
        self.assertFalse((task / 'state.json').exists())
        self.assertNotIn('session', self.task_fields(task))

    def test_start_needs_a_task_folder(self):
        self.assertEqual(self.orch('start', self.project), 2)


class StateCommandTests(Sandbox):
    def test_state_command(self):
        task = self.make_task()
        self.assertEqual(self.output('state', task, 'pr-pending', 'pr=17').strip(), 'pr-pending')
        self.assertEqual(json.loads((task / 'state.json').read_text())['pr'], '17')
        self.assertEqual(self.orch('state', task, 'pr-pending'), 2)
        self.assertIn('needs pr', self.last_err)


class ResumeTests(Sandbox):
    def started(self):
        task = self.make_task()
        self.assertEqual(self.orch('start', task), 0, self.last_err)
        return task

    def test_refuses_while_working(self):
        task = self.started()
        self.assertEqual(self.orch('resume', task, 'ответ'), 2)
        self.assertIn('is working', self.last_err)

    def test_stops_removes_and_continues_the_same_session(self):
        task = self.started()
        original = self.task_fields(task)
        self.set_state(original['session'], 'done')
        self.assertEqual(self.orch('resume', task, 'Ответ Степана: да'), 0, self.last_err)
        self.assertEqual(self.calls()[-2:], [['stop', original['session']], ['rm', original['session']]])
        args = self.launches()[-1]['args']
        self.assertEqual(args[args.index('--resume') + 1], original['session_uuid'])
        self.assertEqual(args[args.index('--name') + 1], 'demo-sts-1')
        self.assertEqual(args[args.index('--permission-mode') + 1], 'auto')
        self.assertTrue(json.loads(args[args.index('--settings') + 1])['permissions']['denyInsteadOfPrompting'])
        self.assertEqual(args[-1], 'Ответ Степана: да')
        self.assertEqual(self.launches()[-1]['cwd'], original['worktree'])
        self.assertEqual(self.task_fields(task)['session'], original['session'])

    def test_resumes_a_vanished_session(self):
        task = self.started()
        session = self.task_fields(task)['session']
        self.drop_session(session)
        self.assertEqual(self.orch('resume', task, 'продолжай'), 0, self.last_err)
        self.assertEqual(self.task_fields(task)['session'], session)

    def test_refuses_when_the_old_session_cannot_be_removed(self):
        task = self.started()
        original = self.task_fields(task)
        self.set_state(original['session'], 'done')
        with mock.patch.dict(os.environ, {'CLAUDE_FAKE_RM_FAILS': '1'}):
            self.assertEqual(self.orch('resume', task, 'продолжай'), 2)
        self.assertIn('could not remove session', self.last_err)
        self.assertEqual(len(self.launches()), 1)
        self.assertEqual(self.task_fields(task)['session'], original['session'])

    def test_recovers_a_launched_but_unrecorded_session(self):
        task = self.started()
        original = self.task_fields(task)
        self.set_state(original['session'], 'done')
        (task / 'task.md').write_text('---\nid: STS-1\nslug: add-thing\nkind: feature\nareas: src\n---\n')
        self.assertEqual(self.orch('resume', task, 'продолжай'), 0, self.last_err)
        fields = self.task_fields(task)
        self.assertEqual((fields['session'], fields['session_uuid']), (original['session'], original['session_uuid']))
        self.assertEqual((fields['worktree'], fields['branch']), (original['worktree'], original['branch']))

    def test_needs_a_session_and_a_worktree(self):
        task = self.make_task()
        self.assertEqual(self.orch('resume', task, 'x'), 2)
        self.assertIn('orch start', self.last_err)
        started = self.make_task('STS-2', 'other')
        self.orch('start', started)
        self.set_state(self.task_fields(started)['session'], 'done')
        git(self.repo, 'worktree', 'remove', '--force', self.task_fields(started)['worktree'])
        self.assertEqual(self.orch('resume', started, 'x'), 2)
        self.assertIn('missing', self.last_err)


if __name__ == '__main__':
    unittest.main()
