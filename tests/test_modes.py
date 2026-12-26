import contextlib
import io
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

import manage


class ModeTests(unittest.TestCase):
    def test_switch_preserve_and_rollback_selection(self):
        with tempfile.TemporaryDirectory() as temp:
            home = Path(temp)
            config = home / 'hyprland.lua'
            config.write_text(manage.ANCHOR + '\n')
            titlebars = home / 'titlebars.so'
            titlebars.touch()
            with patch.multiple(manage, CONFIG=config, MODULE=home/'floating-controls.lua',
                                DEST=home/'runtime', TITLEBARS=titlebars), \
                 patch.object(manage.subprocess, 'run'), \
                 patch.object(manage.subprocess, 'check_output', return_value='') as errors:
                def call(*args):
                    with patch.object(sys, 'argv', ['manage.py', *args]), contextlib.redirect_stdout(io.StringIO()) as out:
                        manage.main()
                    return out.getvalue()
                settings = home / 'runtime' / 'settings.json'
                settings.parent.mkdir()
                settings.write_text('{"mode": "both"}\n')
                self.assertFalse(json.loads(call('status', '--json'))['chrome_titlebar'])
                for mode in manage.MODES:
                    call('install', '--mode', mode)
                    state = json.loads(call('status', '--json'))
                    self.assertEqual(state, {'installed': True, 'mode': mode, 'chrome_titlebar': False})
                call('install', '--mode', 'halves', '--chrome-titlebar')
                call('install')
                self.assertEqual(manage.read_settings(), {'mode': 'halves', 'chrome_titlebar': True})
                previous = config.read_text()
                errors.return_value = 'invalid config'
                with self.assertRaisesRegex(SystemExit, 'rolled back'):
                    call('install', '--mode', 'workspace', '--no-chrome-titlebar')
                self.assertEqual(manage.read_settings(), {'mode': 'halves', 'chrome_titlebar': True})
                self.assertEqual(config.read_text(), previous)
                errors.return_value = ''
                call('install', '--no-chrome-titlebar')
                self.assertEqual(manage.read_settings(), {'mode': 'halves', 'chrome_titlebar': False})

    @unittest.skipUnless(shutil.which('lua'), 'Lua interpreter required')
    def test_lua_registers_only_selected_buttons(self):
        script = r'''
local test_home, module_path, style = arg[1], arg[2], arg[3]
local getenv = os.getenv
os.getenv = function(key) if key == "HOME" then return test_home end return getenv(key) end
local buttons = {}
hl = { plugin = {} }
hl.plugin.load = function(path)
  hl.plugin.hyprbars = { add_button = function(button) table.insert(buttons, button) end }
end
dofile(module_path)
hl.plugin.load("/usr/lib/omarchy-hyprland-titlebars/titlebars.so")
local native = {
  { icon = "□", size = 20 },
  { icon = "−", size = 20 },
  { icon = "×", size = 20 },
}
if style == "shape" then
  native[1].shape = "maximize"
  native[2].shape = "minimize"
  native[3].shape = "close"
  table.insert(native, 3, { icon = "◫", size = 20, shape = "tile" })
end
for _, button in ipairs(native) do hl.plugin.hyprbars.add_button(button) end
for _, button in ipairs(buttons) do print(button.icon, button.size) end
'''
        with tempfile.TemporaryDirectory() as temp:
            settings = Path(temp)/'.local/share/omarchy-floating-controls/settings.json'
            settings.parent.mkdir(parents=True)
            cases = [(None, ['◧','□','◨','−','▶','◀','×']),
                     ('both', ['◧','□','◨','−','▶','◀','×']),
                     ('workspace', ['□','−','▶','◀','×']),
                     ('halves', ['◧','□','◨','−','×']),
                     ('none', ['□','−','×'])]
            for mode, expected in cases:
                with self.subTest(mode=mode):
                    if mode:
                        settings.write_text(json.dumps({'mode': mode}))
                    for style, custom_size in [('glyph', 20), ('shape', 27)]:
                        with self.subTest(style=style):
                            icons = [*expected[:-1], '◫', expected[-1]] if style == 'shape' else expected
                            actual = subprocess.check_output(
                                ['lua', '-', temp, str(manage.ROOT/'hypr/floating-controls.lua'), style],
                                input=script, text=True).splitlines()
                            sizes = [custom_size if icon in '◧◨▶◀' else 20 for icon in icons]
                            self.assertEqual(actual, [f'{icon}\t{size}' for icon, size in zip(icons, sizes)])

    @unittest.skipUnless(shutil.which('lua'), 'Lua interpreter required')
    def test_chrome_titlebar_keeps_other_omarchy_exclusions(self):
        script = r'''
local test_home, module_path, self_framed, chromium = arg[1], arg[2], arg[3], arg[4]
local getenv = os.getenv
os.getenv = function(key) if key == "HOME" then return test_home end return getenv(key) end
o = { self_framed_apps = self_framed, chromium_browsers = chromium }
hl = { plugin = { load = function() end } }
dofile(module_path)
print(o.self_framed_apps)
print(o.chromium_browsers)
'''
        omarchy_chromium = r'((google-)?[cC]hrom(e|ium)|[bB]rave-(browser|origin)|[mM]icrosoft-edge|Vivaldi-stable|helium)'
        cases = [
            (
                r'(((google-)?[cC]hrom(e|ium)|[bB]rave-browser)|org\.gnome\.Papers)',
                omarchy_chromium,
                ('brave-browser', 'org.gnome.Papers'),
                ('brave-browser', 'brave-origin', 'microsoft-edge', 'Vivaldi-stable', 'helium'),
            ),
            (
                r'([bB]rave-browser|(google-)?[cC]hrom(e|ium))',
                r'(google-)?[cC]hrom(e|ium)',
                ('brave-browser',),
                (),
            ),
        ]
        with tempfile.TemporaryDirectory() as temp:
            settings = Path(temp) / '.local/share/omarchy-floating-controls/settings.json'
            settings.parent.mkdir(parents=True)
            for self_framed, chromium, kept_self, kept_chromium in cases:
                for enabled in (False, True):
                    with self.subTest(self_framed=self_framed, chrome_titlebar=enabled):
                        settings.write_text(json.dumps({'mode': 'none', 'chrome_titlebar': enabled}))
                        out = subprocess.check_output(
                            ['lua', '-', temp, str(manage.ROOT / 'hypr/floating-controls.lua'), self_framed, chromium],
                            input=script, text=True).splitlines()
                        self.assertEqual(len(out), 2)
                        sf_pattern, ch_pattern = out
                        for app in ('google-chrome', 'chrome', 'chromium', 'google-chromium'):
                            if enabled:
                                self.assertNotRegex(app, sf_pattern)
                                self.assertNotRegex(app, ch_pattern)
                            else:
                                self.assertRegex(app, sf_pattern)
                                self.assertRegex(app, ch_pattern)
                        for app in kept_self:
                            self.assertRegex(app, sf_pattern)
                        for app in kept_chromium:
                            self.assertRegex(app, ch_pattern)
