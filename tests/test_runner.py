#!/usr/bin/python3 -I
#
# This file is part of openmediavault-rclone.
#
# @license   https://www.gnu.org/licenses/gpl.html GPL Version 3
# @copyright Copyright (c) 2026 openmediavault-rclone contributors
"""Tests for usr/sbin/omv-rclone-run. Need no root, no OMV and no rclone.

The end-to-end cases run the runner in a child process against a fake rclone
(a shell script) that writes a log the way rclone does, so the status file,
the summary line, the stop and the time limit are checked for real.

    python3 -I tests/test_runner.py
"""

import importlib.machinery
import importlib.util
import json
import os
import signal
import subprocess
import sys
import tempfile
import textwrap
import time
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RUNNER = os.path.join(ROOT, 'usr', 'sbin', 'omv-rclone-run')
RESERVED = os.path.join(ROOT, 'usr', 'share', 'openmediavault', 'rclone',
                        'reserved-options.json')
UUID = '0f8fad5b-d9cb-469f-a165-70867728950e'


def load_runner():
    loader = importlib.machinery.SourceFileLoader('omv_rclone_run', RUNNER)
    spec = importlib.util.spec_from_loader('omv_rclone_run', loader)
    module = importlib.util.module_from_spec(spec)
    loader.exec_module(module)
    module.RESERVED_FILE = RESERVED
    return module


runner = load_runner()

SAMPLE_LOG = textwrap.dedent('''\
    2026/12/06 05:00:01 NOTICE: ===== run OLD.1 1 ===== sync a -> b:c
    2026/12/06 05:00:02 INFO  : old.txt: Copied (new)
    2026/12/06 05:00:03 NOTICE: ===== run NEW.2 2 ===== sync a -> b:c
    2026/12/06 05:00:04 INFO  : a.txt: Copied (new)
    2026/12/06 05:00:04 INFO  : b.txt: Copied (replaced existing)
    2026/12/06 05:00:05 INFO  : gone.txt: Deleted
    2026/12/06 05:00:06 ERROR : bad.txt: Failed to copy: quota exceeded
    2026/12/06 05:00:07 INFO  :
    Transferred:   	    1.500 MiB / 1.500 MiB, 100%, 0 B/s, ETA -
    Errors:                 1 (retrying may help)
    Checks:               120 / 120, 100%
    Deleted:                1 (files), 0 (dirs)
    Transferred:            2 / 2, 100%
    Elapsed time:         6.0s
    ''')

FAKE_RCLONE = textwrap.dedent('''\
    #!/bin/sh
    # Fake rclone: finds --log-file, writes rclone-like lines, then behaves
    # as FAKE_MODE says.
    log=""
    prev=""
    for a in "$@"; do
        [ "$prev" = "--log-file" ] && log="$a"
        prev="$a"
    done
    printf '%s\\n' "$*" > "$FAKE_ARGS"
    ts=$(date '+%Y/%m/%d %H:%M:%S')
    case "$FAKE_MODE" in
    ok)
        echo "$ts INFO  : one.txt: Copied (new)" >> "$log"
        echo "$ts INFO  : old.txt: Deleted" >> "$log"
        printf 'Transferred:   \\t    2.000 KiB / 2.000 KiB, 100%%, 0 B/s, ETA -\\nErrors:                 0\\nChecks:                 3 / 3, 100%%\\nTransferred:            1 / 1, 100%%\\n' >> "$log"
        exit 0 ;;
    fail)
        echo "$ts ERROR : one.txt: Failed to copy: permission denied" >> "$log"
        exit 1 ;;
    sleep)
        echo "$ts INFO  : started" >> "$log"
        exec sleep 30 ;;
    esac
    ''')


class ExtraArgs(unittest.TestCase):

    def setUp(self):
        self.reserved = runner.reserved_options()

    def check(self, *args):
        runner.check_extra_args(list(args), self.reserved)

    def test_allowed(self):
        self.check('--transfers', '4', '--drive-chunk-size', '64M',
                   '--max-depth=-1', '--checkers=16')

    def test_short_options_refused(self):
        # -nv would be --dry-run + --verbose.
        for arg in ('-nv', '-v', '-P', '-n'):
            with self.assertRaises(ValueError, msg=arg):
                self.check(arg)

    def test_reserved_names_refused(self):
        for arg in ('--config', '--config=/tmp/x', '--bwlimit=1M',
                    '--exclude-from', '--fast-list', '--dry-run', '--verbose',
                    '--password-command'):
            with self.assertRaises(ValueError, msg=arg):
                self.check(arg)

    def test_reserved_prefixes_refused(self):
        for arg in ('--stats=1s', '--stats-log-level', '--stats-one-line',
                    '--log-file=/tmp/x', '--log-format', '--log-level=DEBUG',
                    '--syslog', '--dump', '--dump-bodies', '--rc',
                    '--rc-addr=:5572', '--metrics-addr=:9000'):
            with self.assertRaises(ValueError, msg=arg):
                self.check(arg)

    def test_reserved_file_matches_rpc_list(self):
        # The RPC service reads the same file; it must parse and be non-empty.
        with open(RESERVED) as f:
            data = json.load(f)
        self.assertIn('--config', data['options'])
        self.assertIn('--stats', data['prefixes'])
        for name in data['options'] + data['prefixes']:
            self.assertTrue(name.startswith('--'), name)


class LogSegment(unittest.TestCase):

    def setUp(self):
        fd, self.log = tempfile.mkstemp()
        with os.fdopen(fd, 'w') as f:
            f.write(SAMPLE_LOG)

    def tearDown(self):
        os.unlink(self.log)

    def test_counts_only_this_run(self):
        start = runner.segment_start(self.log, b'===== run NEW.2', 0)
        counts = runner.parse_segment(self.log, start)
        self.assertEqual(counts['copied'], 2)
        self.assertEqual(counts['deleted'], 1)
        self.assertEqual(counts['errors'], 1)
        self.assertEqual(counts['bytes'], int(1.5 * 1024 ** 2))
        self.assertEqual(counts['checks'], 120)
        self.assertEqual(counts['transferred'], 2)
        self.assertIn('quota exceeded', counts['lasterror'])

    def test_marker_rotated_away(self):
        # copytruncate emptied the file mid-run: what is left is this run's.
        with open(self.log, 'w') as f:
            f.write('2026/12/06 05:00:04 INFO  : a.txt: Copied (new)\n')
        self.assertEqual(runner.segment_start(
            self.log, b'===== run X.9', 10 ** 6), 0)

    def test_tail(self):
        start = runner.segment_start(self.log, b'===== run NEW.2', 0)
        tail = runner.tail_segment(self.log, start, lines=2)
        self.assertEqual(len(tail.splitlines()), 2)
        self.assertNotIn('old.txt', runner.tail_segment(self.log, start))


class EndToEnd(unittest.TestCase):

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        t = self.tmp.name
        self.state = os.path.join(t, 'state')
        os.makedirs(os.path.join(self.state, 'jobs'))
        os.makedirs(os.path.join(self.state, 'status'))
        self.source = os.path.join(t, 'source')
        os.makedirs(self.source)
        self.fake = os.path.join(t, 'rclone')
        with open(self.fake, 'w') as f:
            f.write(FAKE_RCLONE)
        os.chmod(self.fake, 0o755)
        self.args = os.path.join(t, 'args')
        self.logfile = os.path.join(t, 'log', UUID + '.log')
        self.summary = os.path.join(t, 'log', 'jobs.log')
        self.statusfile = os.path.join(self.state, 'status', UUID + '.json')

    def tearDown(self):
        self.tmp.cleanup()

    def write_job(self, **extra):
        job = {
            'uuid': UUID, 'comment': 'Test job', 'mode': 'sync',
            'source': self.source,
            # '/' is always a mount point, and contains the temp dir.
            'mountpoint': '/',
            'remote': 'gdrive', 'remotepath': 'Backup',
            'configfile': '/nonexistent/rclone.conf',
            'logfile': self.logfile, 'statusfile': self.statusfile,
            'summarylog': self.summary,
            'excludefile': '', 'bwlimit': '10M', 'fastlist': True,
            'extraargs': ['--transfers', '4'], 'sendemail': False,
            'timeout': 1,
        }
        job.update(extra)
        with open(os.path.join(self.state, 'jobs', UUID + '.json'), 'w') as f:
            json.dump(job, f)

    def start(self, mode, hour=3600):
        code = ('import importlib.machinery, importlib.util, sys\n'
                'l = importlib.machinery.SourceFileLoader("r", %r)\n'
                's = importlib.util.spec_from_loader("r", l)\n'
                'm = importlib.util.module_from_spec(s); l.exec_module(m)\n'
                'm.RCLONE = %r; m.RESERVED_FILE = %r; m.SECONDS_PER_HOUR = %d\n'
                'sys.argv = ["omv-rclone-run", %r]\n'
                'sys.exit(m.main())\n' % (RUNNER, self.fake, RESERVED, hour, UUID))
        env = dict(os.environ, OMV_RCLONE_STATE_DIR=self.state,
                   FAKE_MODE=mode, FAKE_ARGS=self.args)
        return subprocess.Popen([sys.executable, '-I', '-c', code], env=env,
                                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

    def status(self):
        with open(self.statusfile) as f:
            return json.load(f)

    def test_success(self):
        self.write_job()
        proc = self.start('ok')
        self.assertEqual(proc.wait(20), 0)
        st = self.status()
        self.assertEqual(st['result'], 'success')
        self.assertEqual(
            (st['copied'], st['deleted'], st['errors']), (1, 1, 0))
        self.assertEqual(st['bytes'], 2048)
        with open(self.args) as f:
            args = f.read().split()
        self.assertEqual(args[:3], ['sync', self.source, 'gdrive:Backup'])
        for flag in ('--fast-list', '--bwlimit', '--transfers'):
            self.assertIn(flag, args)
        with open(self.summary) as f:
            line = f.read()
        self.assertRegex(
            line, r'^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d \[Test job\] success copied=1 ')

    def test_failure(self):
        self.write_job()
        proc = self.start('fail')
        self.assertEqual(proc.wait(20), 1)
        st = self.status()
        self.assertEqual(st['result'], 'failed')
        self.assertIn('permission denied', st['message'])

    def test_stop_is_not_a_failure(self):
        self.write_job()
        proc = self.start('sleep')
        for _ in range(100):
            if os.path.exists(self.args):
                break
            time.sleep(0.1)
        proc.send_signal(signal.SIGTERM)
        self.assertEqual(proc.wait(20), 0)
        st = self.status()
        self.assertEqual(st['result'], 'stopped')

    def test_time_limit_is_a_failure(self):
        self.write_job(timeout=1)
        proc = self.start('sleep', hour=1)  # "1 hour" = 1 second
        self.assertEqual(proc.wait(30), 1)
        st = self.status()
        self.assertEqual(st['result'], 'failed')
        self.assertIn('Time limit', st['message'])

    def test_reserved_extra_arg_refused_before_rclone(self):
        self.write_job(extraargs=['--stats-log-level', 'DEBUG'])
        proc = self.start('ok')
        self.assertEqual(proc.wait(20), 2)
        self.assertFalse(os.path.exists(self.args))  # rclone never started
        self.assertEqual(self.status()['result'], 'failed')

    def test_unmounted_source_refused(self):
        # A mount point that is not mounted: a sync would wipe the remote.
        self.write_job(mountpoint=self.source)
        proc = self.start('ok')
        self.assertEqual(proc.wait(20), 3)
        self.assertFalse(os.path.exists(self.args))
        self.assertIn('not mounted', self.status()['message'])

    def test_source_outside_its_file_system_refused(self):
        # A symlink in the shared folder pointing elsewhere: refused, even
        # though the file system itself is mounted.
        os.rmdir(self.source)
        os.symlink('/etc', self.source)
        saved = runner.is_mounted
        runner.is_mounted = lambda path: True
        try:
            problem = runner.source_problem({
                'mountpoint': self.tmp.name, 'source': self.source})
        finally:
            runner.is_mounted = saved
        self.assertIn('leads outside', problem)

    def test_bad_uuid(self):
        out = subprocess.run([sys.executable, '-I', RUNNER, '../../etc/x'],
                             capture_output=True)
        self.assertEqual(out.returncode, 2)


if __name__ == '__main__':
    unittest.main(verbosity=2)
