"""Exercise the macOS installer with disposable paths, fake launchd and a fake daemon."""
from pathlib import Path
import os
import subprocess
import tempfile
import unittest

SCRIPTS = Path(__file__).resolve().parent
LABEL = 'com.nathan.fancontrold'


class Install(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.dir = self.root / 'jobs'
        self.bin = self.root / 'lib/fancontrold'
        self.config = self.root / 'config/config.json'
        for d in ('jobs', 'lib', 'config', 'Resources', 'MacOS', 'mock'):
            (self.root / d).mkdir()
        self.config.write_text('original config')
        self.bin.write_text('original binary')
        self.add_job(LABEL)
        def executable(path, script):
            path.write_text('#!/bin/bash\n' + script)
            path.chmod(0o755)

        executable(self.root/'MacOS/fancontrold', '''
case "$1" in
  --check-hardware) [ ! -f nofans ];;
  --release) [ ! -f manual ];;
  --check-service) [ ! -f offline ];;
  *) exit 1;;
esac
''')
        executable(self.root/'mock/launchctl', '''
name=$(basename "$2" .plist)
case "$1" in
  print) [ "$2" = system ] || [ -f "$name.active" ];;
  bootout) [ ! -f stuck ] && rm -f "$name.active";;
  bootstrap) test -f "$3" && touch "$(basename "$3" .plist).active";;
  *) exit 1;;
esac
''')
        for cmd, body in dict(id='echo 0', pgrep='exit 1', sleep=':', chown=':',
                              install='if [ "$1" != -d ]; then cp -p "$7" "$8"; fi').items():
            executable(self.root/'mock'/cmd, body)
        mapping = {'/Library/LaunchDaemons': 'jobs', '/usr/local/libexec': 'lib',
                   '/var/run/fancontrol.sock': 'sock', '/var/run/fanbar-install.lock': 'install.lock', '/private/tmp': 'tmpdir',
                   '/Library/Application Support/FanControl': 'config'}
        (self.root/'tmpdir').mkdir()
        for name in ('install.sh', 'service.sh', 'uninstall.sh'):
            script = (SCRIPTS/name).read_text()
            for src, dest in mapping.items():
                script = script.replace(src, str(self.root/dest))
            (self.root/'Resources'/name).write_text(script)

    def add_job(self, job):
        (self.dir/(job+'.plist')).write_text('original job')
        (self.root/(job+'.active')).touch()

    def run_script(self, name='install', success=True):
        result = subprocess.run(['/bin/bash', 'Resources/'+name+'.sh'], cwd=self.root,
                                env={'PATH': str(self.root/'mock')+':/bin:/usr/bin:/usr/sbin'},
                                capture_output=True, text=True, timeout=10)
        self.assertEqual(result.returncode == 0, success, result.stdout + result.stderr)
        if name == 'install':
            self.assertEqual(self.config.read_text(), 'original config')

    def test_parallel_install_blocked(self):
        (self.root/'install.lock').write_text(str(os.getpid()) + '\n')
        self.run_script(success=False)
        self.assertTrue((self.root/(LABEL+'.active')).exists())

    def test_upgrade_then_reinstall(self):
        for _ in range(2):
            self.run_script()
            self.assertTrue((self.root/(LABEL+'.active')).exists())
            self.assertNotEqual(self.bin.read_text(), 'original binary')
            self.assertNotEqual((self.dir/(LABEL+'.plist')).read_text(), 'original job')

    def test_rollback_if_unhealthy(self):
        (self.root/'offline').touch()
        self.run_script(success=False)
        self.assertEqual(self.bin.read_text(), 'original binary')
        self.assertTrue((self.root/(LABEL+'.active')).exists())
        self.assertEqual((self.dir/(LABEL+'.plist')).read_text(), 'original job')

    def test_no_fans(self):
        (self.root/'nofans').touch()
        self.run_script(success=False)
        self.assertTrue((self.root/(LABEL+'.active')).exists())

    def test_stop_failure(self):
        (self.root/'stuck').touch()
        for name in ('install', 'uninstall'):
            self.run_script(name, success=False)
            self.assertTrue(self.config.exists())
            self.assertEqual(self.bin.read_text(), 'original binary')

    def test_unconfirmed_release(self):
        (self.root/'manual').touch()
        self.run_script('uninstall', success=False)
        self.assertTrue(self.config.exists())
        self.assertTrue(self.bin.exists())

    def test_uninstall(self):
        self.run_script('uninstall')
        self.assertFalse(self.config.exists())
        self.assertFalse(self.bin.exists())
        self.assertEqual(list(self.dir.iterdir()), [])
        self.assertEqual(list(self.root.glob('*.active')), [])


if __name__ == '__main__':
    if os.geteuid() == 0:
        raise SystemExit('Run these simulations as a normal user only.')
    unittest.main()
