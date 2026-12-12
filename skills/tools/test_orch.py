#!/usr/bin/env python3
import json
import os
from pathlib import Path
import subprocess
import unittest
from unittest import mock

from orch_testkit import Sandbox, git
import orch_cli as oc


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
        self.assertEqual(args[args.index('--add-dir') + 1], str(task))
        self.assertEqual(args[-2], '--')
        self.assertEqual(args.index('--'), len(args) - 2)
        self.assertIn(f'Task folder: {task}.', args[-1])
        self.assertIn('Orchestrator session: orch-demo.', args[-1])
        self.assertIn('Mode: погнали.', args[-1])
        self.assertIn('Start: auto.', args[-1])
        fields = self.task_fields(task)
        session = self.sessions()[-1]
        self.assertEqual((fields['session'], fields['session_uuid']), (session['id'], session['sessionId']))
        self.assertEqual((session['state'], type(session['pid'])), ('working', int))
        self.assertEqual((fields['branch'], fields['worktree']), ('feature/sts-1-add-thing', str(worktree)))
        self.assertEqual(self.last_out.strip(), session['id'])
        self.assertEqual(json.loads((task / 'state.json').read_text())['phase'], 'working')
        trusted = json.loads((self.config / '.claude.json').read_text())
        self.assertEqual(trusted, {'projects': {str(worktree): {'hasTrustDialogAccepted': True}}})

    def test_trust_keeps_the_rest_of_the_config(self):
        config = self.config / '.claude.json'
        worktree = str(self.repo.parent / 'demo-sts-1')
        config.write_text(json.dumps({'numStartups': 4, 'projects': {'/elsewhere': {'allowedTools': ['x']},
                                                                     worktree: {'lastCost': 1}}}))
        config.chmod(0o640)
        self.assertEqual(self.orch('start', self.make_task()), 0, self.last_err)
        data = json.loads(config.read_text())
        self.assertEqual(data, {'numStartups': 4, 'projects': {
            '/elsewhere': {'allowedTools': ['x']}, worktree: {'lastCost': 1, 'hasTrustDialogAccepted': True}}})
        self.assertEqual(config.stat().st_mode & 0o777, 0o640)
        self.assertEqual([p.name for p in self.config.iterdir()], ['.claude.json'])

    def test_broken_config_stops_the_start(self):
        (self.config / '.claude.json').write_text('{')
        task = self.make_task()
        self.assertEqual(self.orch('start', task), 2)
        self.assertIn('.claude.json', self.last_err)
        self.assertEqual(self.launches(), [])
        self.assertFalse((task / 'state.json').exists())

    def test_fake_takes_everything_after_double_dash_as_the_prompt(self):
        short = oc.background(['--', '--name'], cwd=self.base)
        self.assertEqual(oc.find(oc.agents(), sid=short)['name'], '--name')
        self.assertEqual(oc.run(['-p', '--', '--bg']).returncode, 0)
        self.assertEqual(self.prints()[-1]['args'], ['-p', '--', '--bg'])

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

    def test_refuses_a_foreign_repository_at_the_worktree_path(self):
        task = self.make_task()
        self.independent(self.repo.parent / 'demo-sts-1', 'feature/sts-1-add-thing')
        self.assertEqual(self.orch('start', task), 2)
        self.assertIn('not a worktree of', self.last_err)
        self.assertEqual(self.launches(), [])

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
        self.assertEqual(self.output('state', task, 'keep', 'tracker_pending=In Review').strip(), 'pr-pending')
        state = json.loads((task / 'state.json').read_text())
        self.assertEqual((state['pr'], state['tracker_pending']), ('17', 'In Review'))

    def test_keep_without_state_fails(self):
        self.assertEqual(self.orch('state', self.make_task(), 'keep', 'tracker_pending='), 2)
        self.assertTrue(self.last_err.startswith('orch: '))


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
        (self.config / '.claude.json').unlink()
        self.assertEqual(self.orch('resume', task, 'Ответ Степана: да'), 0, self.last_err)
        self.assertEqual(self.calls()[-2:], [['stop', original['session']], ['rm', original['session']]])
        args = self.launches()[-1]['args']
        self.assertEqual(args[args.index('--resume') + 1], original['session_uuid'])
        self.assertEqual(args[args.index('--name') + 1], 'demo-sts-1')
        self.assertEqual(args[args.index('--permission-mode') + 1], 'auto')
        self.assertTrue(json.loads(args[args.index('--settings') + 1])['permissions']['denyInsteadOfPrompting'])
        self.assertEqual(args[args.index('--add-dir') + 1], str(task))
        self.assertEqual(args[-2:], ['--', 'Ответ Степана: да'])
        self.assertEqual(self.launches()[-1]['cwd'], original['worktree'])
        self.assertEqual(self.task_fields(task)['session'], original['session'])
        trusted = json.loads((self.config / '.claude.json').read_text())
        self.assertTrue(trusted['projects'][original['worktree']]['hasTrustDialogAccepted'])

    def test_resume_text_is_never_an_option(self):
        task = self.started()
        self.set_state(self.task_fields(task)['session'], 'done')
        text = '--settings={"permissions":{"denyInsteadOfPrompting":false}}'
        self.assertEqual(self.orch('resume', task, '--', text), 0, self.last_err)
        args = self.launches()[-1]['args']
        self.assertEqual(args[-2:], ['--', text])
        self.assertEqual(args.count('--'), 1)

    def test_resumes_a_working_session_without_a_process(self):
        task = self.started()
        self.set_state(self.task_fields(task)['session'], 'working', alive=False)
        self.assertEqual(self.orch('resume', task, 'продолжай'), 0, self.last_err)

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

    def test_refuses_a_foreign_repository_or_branch(self):
        task = self.started()
        fields = self.task_fields(task)
        self.set_state(fields['session'], 'done')
        git(fields['worktree'], 'checkout', '--quiet', '-b', 'feature/elsewhere')
        self.assertEqual(self.orch('resume', task, 'x'), 2)
        self.assertIn('not feature/sts-1-add-thing', self.last_err)
        git(self.repo, 'worktree', 'remove', '--force', fields['worktree'])
        self.independent(Path(fields['worktree']), fields['branch'])
        self.assertEqual(self.orch('resume', task, 'x'), 2)
        self.assertIn('not a worktree of', self.last_err)
        self.assertEqual(len(self.launches()), 1)

    def test_accepts_a_worktree_in_the_middle_of_a_rebase(self):
        task = self.started()
        fields = self.task_fields(task)
        worktree = fields['worktree']
        self.set_state(fields['session'], 'done')
        (Path(worktree) / 'clash.txt').write_text('one\n')
        git(worktree, 'add', 'clash.txt')
        git(worktree, 'commit', '--quiet', '-m', 'a')
        git(worktree, 'branch', 'side', 'HEAD~1')
        git(worktree, 'checkout', '--quiet', 'side')
        (Path(worktree) / 'clash.txt').write_text('three\n')
        git(worktree, 'add', 'clash.txt')
        git(worktree, 'commit', '--quiet', '-m', 'b')
        git(worktree, 'checkout', '--quiet', fields['branch'])
        rebase = subprocess.run(['git', '-C', worktree, 'rebase', 'side'], capture_output=True)
        self.assertNotEqual(rebase.returncode, 0)
        self.assertEqual(git(worktree, 'rev-parse', '--abbrev-ref', 'HEAD'), 'HEAD')
        self.assertEqual(self.orch('resume', task, 'x'), 0, self.last_err)

    def test_refuses_a_detached_head_without_a_rebase(self):
        task = self.started()
        fields = self.task_fields(task)
        self.set_state(fields['session'], 'done')
        git(fields['worktree'], 'checkout', '--quiet', '--detach')
        self.assertEqual(self.orch('resume', task, 'x'), 2)
        self.assertIn('not feature/sts-1-add-thing', self.last_err)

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


class StatusTests(Sandbox):
    def start(self, tid, slug):
        task = self.make_task(tid, slug)
        self.assertEqual(self.orch('start', task), 0, self.last_err)
        return task, self.task_fields(task)['session']

    def test_flags(self):
        _, stopped = self.start('STS-1', 'a')
        self.set_state(stopped, 'done')
        _, vanished = self.start('STS-2', 'b')
        self.drop_session(vanished)
        _, blocked = self.start('STS-3', 'c')
        self.set_state(blocked, 'blocked')
        pending, _ = self.start('STS-4', 'd')
        self.orch('state', pending, 'pr-pending', 'pr=9', 'tracker_pending=In Review')
        finishing, _ = self.start('STS-5', 'e')
        self.orch('state', finishing, 'done', 'merged=abc')
        self.make_task('STS-6', 'f')
        broken = self.make_task('STS-7', 'g')
        (broken / 'task.md').write_text('---\nid: STS-7\n---\n')
        finished, finished_session = self.start('STS-8', 'h')
        self.orch('state', finished, 'done', 'merged=def')
        self.set_state(finished_session, 'done')
        waiting, waiting_session = self.start('STS-9', 'i')
        self.orch('state', waiting, 'waiting-ok', 'action=push в main')
        self.drop_session(waiting_session)
        unrecorded, _ = self.start('STS-10', 'j')
        (unrecorded / 'task.md').write_text('---\nid: STS-10\nslug: j\nkind: feature\n---\n')
        asking, asking_session = self.start('STS-11', 'k')
        self.orch('state', asking, 'waiting-owner', 'reason=discuss')
        self.set_state(asking_session, 'blocked')
        out = self.output('status', self.project)
        self.assertIn('STS-1 phase=working session=done flags=stopped\n', out)
        self.assertIn('STS-2 phase=working session=missing flags=vanished\n', out)
        self.assertIn('STS-3 phase=working session=blocked flags=blocked\n', out)
        self.assertIn('STS-11 phase=waiting-owner session=blocked flags=-\n', out)
        self.assertIn('STS-4 phase=pr-pending session=working flags=check-pr,tracker-pending\n', out)
        self.assertIn('STS-5 phase=done session=working flags=-\n', out)
        self.assertIn('STS-6 phase=new session=- flags=-\n', out)
        self.assertIn('STS-7 error=task.md has no slug\n', out)
        self.assertIn('STS-8 phase=done session=done flags=cleanup\n', out)
        self.assertIn('STS-9 phase=waiting-ok session=missing flags=vanished\n', out)
        self.assertIn('STS-10 phase=working session=working flags=-\n', out)
        self.assertTrue(out.endswith('lock: free\n'))

    def test_dead_sessions(self):
        _, failed = self.start('STS-1', 'a')
        self.set_state(failed, 'failed', alive=False)
        _, stopped = self.start('STS-2', 'b')
        oc.run(['stop', stopped])
        _, gone = self.start('STS-3', 'c')
        self.set_state(gone, 'working', alive=False)
        integrating, blocked = self.start('STS-4', 'd')
        self.orch('state', integrating, 'integrating')
        self.set_state(blocked, 'blocked', alive=False)
        _, done = self.start('STS-5', 'e')
        self.set_state(done, 'done')
        never = self.make_task('STS-6', 'f')
        self.orch('state', never, 'working')
        out = self.output('status', self.project)
        self.assertIn('STS-1 phase=working session=failed flags=stopped\n', out)
        self.assertIn('STS-2 phase=working session=stopped flags=stopped\n', out)
        self.assertIn('STS-3 phase=working session=stopped flags=stopped\n', out)
        self.assertIn('STS-4 phase=integrating session=stopped flags=stopped\n', out)
        self.assertIn('STS-5 phase=working session=done flags=stopped\n', out)
        self.assertIn('STS-6 phase=working session=- flags=vanished\n', out)

    def test_no_cleanup_while_the_task_holds_the_lock(self):
        task, session = self.start('STS-1', 'a')
        self.orch('state', task, 'done', 'merged=abc')
        self.set_state(session, 'done')
        holder = subprocess.Popen(['sleep', '300'])
        self.addCleanup(holder.wait)
        self.addCleanup(holder.kill)
        with mock.patch.dict(os.environ, {'CLAUDE_PID': str(holder.pid)}):
            self.assertEqual(self.orch('lock', 'acquire', task, '--wait', '0'), 0, self.last_err)
        self.assertIn('STS-1 phase=done session=done flags=-\n', self.output('status', self.project))

    def test_status_of_an_empty_project(self):
        self.assertEqual(self.output('status', self.project), 'lock: free\n')


class SessionStateTests(unittest.TestCase):
    def test_state_of(self):
        cases = ((None, 'missing'), ({'state': 'working', 'pid': 7}, 'working'), ({'state': 'working'}, 'stopped'),
                 ({'state': 'blocked', 'pid': 7}, 'blocked'), ({'state': 'blocked'}, 'stopped'),
                 ({'state': 'done', 'pid': 7}, 'done'), ({'state': 'done'}, 'done'), ({'status': 'failed'}, 'failed'),
                 ({'status': 'working'}, 'stopped'), ({'state': 'stopped'}, 'stopped'))
        for entry, expected in cases:
            self.assertEqual(oc.state_of(entry), expected, entry)


class LockCommandTests(Sandbox):
    def test_lock_cli(self):
        task = self.make_task()
        holder = subprocess.Popen(['sleep', '300'])
        self.addCleanup(holder.wait)
        self.addCleanup(holder.kill)
        with mock.patch.dict(os.environ, {'CLAUDE_PID': str(holder.pid)}):
            self.assertEqual(self.orch('lock', 'acquire', task, '--wait', '0'), 0, self.last_err)
            self.assertIn('lock: held task=STS-1', self.output('lock', 'status', task))
            self.assertEqual(self.orch('lock', 'release', task, '--dirty'), 0, self.last_err)
        self.assertIn('lock: free dirty task=STS-1', self.output('lock', 'status', self.project))
        other = subprocess.Popen(['sleep', '300'])
        self.addCleanup(other.wait)
        self.addCleanup(other.kill)
        with mock.patch.dict(os.environ, {'CLAUDE_PID': str(other.pid)}):
            self.assertEqual(self.orch('lock', 'acquire', task, '--wait', '0'), 3)
        self.assertEqual(self.orch('lock', 'release', self.project), 2)
        self.assertEqual(self.orch('lock', 'release', self.project, '--force'), 0, self.last_err)
        self.assertIn('lock: free dirty', self.output('lock', 'status', self.project))

    def test_acquire_counts_a_working_session_as_the_holder(self):
        task = self.make_task()
        first = subprocess.Popen(['sleep', '300'])
        with mock.patch.dict(os.environ, {'CLAUDE_PID': str(first.pid), 'CLAUDE_CODE_SESSION_ID': 'sess-a'}):
            self.assertEqual(self.orch('lock', 'acquire', task, '--wait', '0'), 0, self.last_err)
        first.kill()
        first.wait()
        self.edit_sessions(lambda items: items + [{'id': 'sess-a', 'sessionId': 'sess-a', 'name': 'demo-sts-1',
                                                   'kind': 'background', 'state': 'working', 'pid': 1}])
        other = subprocess.Popen(['sleep', '300'])
        self.addCleanup(other.wait)
        self.addCleanup(other.kill)
        with mock.patch.dict(os.environ, {'CLAUDE_PID': str(other.pid), 'CLAUDE_CODE_SESSION_ID': 'sess-b'}):
            self.assertEqual(self.orch('lock', 'acquire', task, '--wait', '0'), 1, self.last_err)
            self.set_state('sess-a', 'done')
            self.assertEqual(self.orch('lock', 'acquire', task, '--wait', '0'), 3, self.last_err)

    def test_acquire_needs_a_task_folder(self):
        self.assertEqual(self.orch('lock', 'acquire', self.project), 2)


if __name__ == '__main__':
    unittest.main()
