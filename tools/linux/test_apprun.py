"""AppRun gives desktop Linux the fast renderer defaults without the Deck-only settings."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

APPRUN = Path(__file__).resolve().parent / 'AppRun'
FAST_DEFAULTS = ('FE3H_TIMED_SYNC', 'FE3H_LIGHTING_SCF', 'FE3H_COMPUTE_SCF', 'FE3H_SPARSE_LOCAL', 'FE3H_WARM_PROFILE')
DECK_ONLY = ('FE3H_HANDHELD', 'FE3H_NATIVE_HALF', 'FE3H_EFFECT_SCALE_FIX', 'FE3H_LIMITER_MARGIN_US')


class AppRun(unittest.TestCase):
    def launch(self, **overrides):
        """The environment the game gets; FE3H_DECK_PROFILE=0 makes a Deck behave as a desktop."""
        with tempfile.TemporaryDirectory(prefix='FE3H apprun ') as temporary:
            root = Path(temporary)
            (root / 'usr/bin').mkdir(parents=True)
            shutil.copy2(APPRUN, root / 'AppRun')
            game = root / 'usr/bin/fe3hrecomp'
            game.write_text('#!/bin/sh\nexec env -0\n')
            game.chmod(0o755)
            # A minimal environment: a failed assertion prints it, and CI logs are public.
            env = {'PATH': os.environ['PATH'], 'LARECOMP_DATA_ROOT': str(root), 'FE3H_DECK_PROFILE': '0', **overrides}
            out = subprocess.run(['sh', str(root / 'AppRun')], env=env, check=True, capture_output=True, timeout=20).stdout
        return dict(item.split('=', 1) for item in out.decode().split('\0') if item)

    def test_desktop_uses_fast_defaults(self):
        env = self.launch()
        for name in FAST_DEFAULTS:
            self.assertEqual(env.get(name), '1', name)

    def test_desktop_leaves_deck_only_settings_alone(self):
        env = self.launch()
        for name in DECK_ONLY:
            self.assertNotIn(name, env)

    def test_zero_disables_each_fast_default(self):
        for name in FAST_DEFAULTS:
            with self.subTest(name):
                env = self.launch(**{name: '0'})
                # The renderer tests some of these for presence, so "0" must not reach it.
                self.assertNotIn(name, env)
                for other in FAST_DEFAULTS:
                    if other != name:
                        self.assertEqual(env.get(other), '1', other)


if __name__ == '__main__':
    unittest.main()
