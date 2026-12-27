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
                 patch.object(manage, 'read_default_floating', return_value=False), \
                 patch.object(manage, 'sync_drag_helper') as drag_sync, \
                 patch.object(manage, 'notify_service'), \
                 patch.object(manage.subprocess, 'run'), \
                 patch.object(manage.subprocess, 'check_output', return_value='') as errors:
                def call(*args):
                    with patch.object(sys, 'argv', ['manage.py', *args]), contextlib.redirect_stdout(io.StringIO()) as out:
                        manage.main()
                    return out.getvalue()
                settings = home / 'runtime' / 'settings.json'
                settings.parent.mkdir()
                settings.write_text('{"mode": "both"}\n')
                initial = json.loads(call('status', '--json'))
                self.assertFalse(initial['chrome_titlebar'])
                self.assertEqual(initial['tile_button'], 'tile')
                self.assertFalse(initial['drag_snap'])
                self.assertTrue(initial['top_picker'])
                self.assertFalse(initial['snap_assist'])
                self.assertFalse(initial['magnetic_snap'])
                for mode in manage.MODES:
                    call('install', '--mode', mode)
                    state = json.loads(call('status', '--json'))
                    self.assertEqual(state['mode'], mode)
                    self.assertTrue(state['installed'])
                call(
                    'install', '--mode', 'halves', '--tile-button', 'picker',
                    '--chrome-titlebar', '--drag-snap', '--no-top-picker',
                    '--snap-assist', '--magnetic-snap',
                )
                call('install')
                saved = manage.read_settings()
                self.assertEqual(saved['mode'], 'halves')
                self.assertEqual(saved['tile_button'], 'picker')
                self.assertTrue(saved['chrome_titlebar'])
                self.assertTrue(saved['drag_snap'])
                self.assertFalse(saved['top_picker'])
                self.assertTrue(saved['snap_assist'])
                self.assertTrue(saved['magnetic_snap'])
                drag_sync.assert_called_with(True)
                previous = config.read_text()
                errors.return_value = 'invalid config'
                with self.assertRaisesRegex(SystemExit, 'rolled back'):
                    call('install', '--mode', 'workspace', '--tile-button', 'hide', '--no-chrome-titlebar', '--no-drag-snap')
                self.assertEqual(manage.read_settings()['mode'], 'halves')
                self.assertEqual(manage.read_settings()['tile_button'], 'picker')
                self.assertTrue(manage.read_settings()['chrome_titlebar'])
                self.assertTrue(manage.read_settings()['drag_snap'])
                self.assertEqual(config.read_text(), previous)
                errors.return_value = ''
                call('install', '--no-chrome-titlebar', '--no-drag-snap', '--tile-button', 'hide')
                self.assertFalse(manage.read_settings()['chrome_titlebar'])
                self.assertFalse(manage.read_settings()['drag_snap'])
                self.assertEqual(manage.read_settings()['tile_button'], 'hide')
                drag_sync.assert_called_with(False)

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
  table.insert(native, 3, { icon = "◫", size = 20, shape = "tile", action = "omarchy-hyprland-window-tile %WINDOW%" })
end
for _, button in ipairs(native) do hl.plugin.hyprbars.add_button(button) end
for _, button in ipairs(buttons) do print(button.icon, button.size, button.action or "") end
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
                            got = ['\t'.join(line.split('\t')[:2]) for line in actual]
                            self.assertEqual(got, [f'{icon}\t{size}' for icon, size in zip(icons, sizes)])

    @unittest.skipUnless(shutil.which('lua'), 'Lua interpreter required')
    def test_tile_button_picker_and_hide_and_magnetic_snap(self):
        script = r'''
local test_home, module_path = arg[1], arg[2]
local getenv = os.getenv
os.getenv = function(key) if key == "HOME" then return test_home end return getenv(key) end
local buttons = {}
local snap_enabled = false
hl = {
  plugin = {},
  config = function(cfg)
    if cfg and cfg.general and cfg.general.snap and cfg.general.snap.enabled then
      snap_enabled = true
    end
  end
}
hl.plugin.load = function(path)
  hl.plugin.hyprbars = { add_button = function(button) table.insert(buttons, button) end }
end
dofile(module_path)
hl.plugin.load("/usr/lib/omarchy-hyprland-titlebars/titlebars.so")
for _, button in ipairs({
  { icon = "×", size = 20, shape = "close", action = "close" },
  { icon = "◫", size = 20, shape = "tile", action = "omarchy-hyprland-window-tile %WINDOW%" },
  { icon = "□", size = 20, shape = "maximize", action = "max" },
  { icon = "−", size = 20, shape = "minimize", action = "min" },
}) do hl.plugin.hyprbars.add_button(button) end
print("SNAP:" .. tostring(snap_enabled))
for _, button in ipairs(buttons) do print(button.icon .. "|" .. (button.action or "")) end
'''
        with tempfile.TemporaryDirectory() as temp:
            settings = Path(temp) / '.local/share/omarchy-floating-controls/settings.json'
            settings.parent.mkdir(parents=True)

            settings.write_text(json.dumps({'mode': 'none', 'tile_button': 'picker', 'magnetic_snap': True}))
            out = subprocess.check_output(
                ['lua', '-', temp, str(manage.ROOT / 'hypr/floating-controls.lua')],
                input=script, text=True).splitlines()
            self.assertEqual(out[0], 'SNAP:true')
            self.assertIn('◫|omarchy-shell floating-controls picker %WINDOW%', out[1:])

            settings.write_text(json.dumps({'mode': 'none', 'tile_button': 'hide', 'magnetic_snap': False}))
            out = subprocess.check_output(
                ['lua', '-', temp, str(manage.ROOT / 'hypr/floating-controls.lua')],
                input=script, text=True).splitlines()
            self.assertEqual(out[0], 'SNAP:false')
            self.assertFalse(any(line.startswith('◫|') for line in out[1:]))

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
