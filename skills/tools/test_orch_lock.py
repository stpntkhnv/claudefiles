#!/usr/bin/env python3
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time
import unittest
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'lib/py'))
import orch_files as of
import orch_lock as ol


class LockTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        patcher = mock.patch.dict(os.environ, {'XDG_STATE_HOME': temp.name})
        patcher.start()
        self.addCleanup(patcher.stop)
        self.a = self.process()
        self.b = self.process()

    def process(self):
        proc = subprocess.Popen(['sleep', '300'])
        self.addCleanup(proc.wait)
        self.addCleanup(proc.kill)
        return proc

    def holder(self, proc, session=''):
        return mock.patch.dict(os.environ, {'CLAUDE_PID': str(proc.pid), 'CLAUDE_CODE_SESSION_ID': session})

    def lease(self):
        return json.loads(ol.lease_path('demo').read_text())

    def test_free_lock_is_acquired_once(self):
        with self.holder(self.a):
            self.assertEqual(ol.acquire('demo', 'STS-1', 0)[0], 0)
            self.assertEqual(ol.acquire('demo', 'STS-1', 0)[0], 0)
        lease = self.lease()
        self.assertEqual((lease['pid'], lease['task'], lease['dirty']), (self.a.pid, 'STS-1', False))

    def test_second_holder_waits_then_gives_up(self):
        with self.holder(self.a):
            ol.acquire('demo', 'STS-1', 0)
        with self.holder(self.b):
            started = time.monotonic()
            code, message = ol.acquire('demo', 'STS-2', 0.002, poll=0.02)
        self.assertEqual(code, 1)
        self.assertIn('STS-1', message)
        self.assertGreaterEqual(time.monotonic() - started, 0.1)

    def test_dead_holder_hands_over_with_restore(self):
        with self.holder(self.a):
            ol.acquire('demo', 'STS-1', 0)
        self.a.kill()
        self.a.wait()
        with self.holder(self.b):
            self.assertEqual(ol.acquire('demo', 'STS-2', 0)[0], 3)
            self.assertEqual(ol.release('demo')[0], 0)
            self.assertEqual(ol.acquire('demo', 'STS-2', 0)[0], 0)

    def test_reused_pid_with_other_start_time_does_not_hold(self):
        ol.lease_path('demo').write_text(json.dumps({'pid': self.a.pid, 'started': '1', 'session': '',
                                                     'task': 'STS-1', 'since': 0, 'dirty': False}))
        with self.holder(self.b):
            self.assertEqual(ol.acquire('demo', 'STS-2', 0)[0], 3)

    def test_dirty_release_makes_next_holder_restore(self):
        with self.holder(self.a):
            ol.acquire('demo', 'STS-1', 0)
            self.assertEqual(ol.release('demo', dirty=True)[0], 0)
        with self.holder(self.b):
            self.assertEqual(ol.acquire('demo', 'STS-2', 0)[0], 3)

    def test_only_holder_releases_without_force(self):
        with self.holder(self.a):
            ol.acquire('demo', 'STS-1', 0)
        with self.holder(self.b):
            self.assertEqual(ol.release('demo')[0], 1)
            self.assertEqual(ol.acquire('demo', 'STS-2', 0)[0], 1)

    def test_release_of_free_lock(self):
        with self.holder(self.a):
            self.assertEqual(ol.release('demo'), (0, 'not held'))

    def test_force_refuses_working_holder_and_leaves_dirty(self):
        with self.holder(self.a, session='sess-a'):
            ol.acquire('demo', 'STS-1', 0)
        self.assertEqual(ol.release('demo', force=True, session_state=lambda sid: 'working')[0], 1)
        self.assertEqual(ol.release('demo', force=True, session_state=lambda sid: 'done')[0], 0)
        with self.holder(self.b):
            self.assertEqual(ol.acquire('demo', 'STS-2', 0)[0], 3)

    def test_without_claude_pid_fails(self):
        with mock.patch.dict(os.environ, {'CLAUDE_PID': ''}):
            with self.assertRaises(of.OrchError):
                ol.acquire('demo', 'STS-1', 0)

    def test_describe(self):
        working = lambda sid: 'working'
        self.assertEqual(ol.describe('demo', '2', working), 'lock: free')
        with self.holder(self.a, session='sess-a'):
            ol.acquire('demo', 'STS-1', 0)
        self.assertEqual(ol.describe('demo', '2', working), f'lock: held task=STS-1 pid={self.a.pid} age=0m flags=-')
        self.assertIn('flags=holder-stopped', ol.describe('demo', '2', lambda sid: 'done'))
        lease = self.lease()
        lease['since'] -= 3 * 3600
        ol.lease_path('demo').write_text(json.dumps(lease))
        self.assertIn('stale', ol.describe('demo', '2', working))
        self.a.kill()
        self.a.wait()
        self.assertIn('holder-dead', ol.describe('demo', '2', working))
        with self.holder(self.b):
            ol.acquire('demo', 'STS-2', 0)
            ol.release('demo', dirty=True)
        self.assertEqual(ol.describe('demo', '2', working), 'lock: free dirty task=STS-2')


if __name__ == '__main__':
    unittest.main()
