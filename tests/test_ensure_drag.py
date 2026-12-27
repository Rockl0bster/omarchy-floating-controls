import importlib.machinery
import importlib.util
import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch


SCRIPT_PATH = Path(__file__).resolve().parent.parent / 'bin/floating-controls-ensure-drag'


def load_ensure_drag():
    loader = importlib.machinery.SourceFileLoader('floating_controls_ensure_drag', str(SCRIPT_PATH))
    spec = importlib.util.spec_from_loader(loader.name, loader)
    module = importlib.util.module_from_spec(spec)
    loader.exec_module(module)
    return module


ensure_drag = load_ensure_drag()


class EnsureDragTests(unittest.TestCase):
    def _setup_env(self, temp):
        dest = Path(temp) / 'runtime'
        dest.mkdir(parents=True)
        src = dest / 'hypr-plugin/floating-controls-drag.cpp'
        src.parent.mkdir(parents=True)
        src.write_text('// stub\n')
        os.utime(src, (1700000200, 1700000200))
        settings = dest / 'settings.json'
        settings.write_text(json.dumps({'drag_snap': True}) + '\n')
        return dest, src, settings

    def test_updates_active_path_before_unload_on_rebuild(self):
        with tempfile.TemporaryDirectory() as temp:
            dest, src, settings = self._setup_env(temp)
            old_so = (dest / 'drag-abc123-1700000100.so').resolve()
            old_so.write_bytes(b'old')
            active_file = dest / 'drag-active.path'
            active_file.write_text(str(old_so) + '\n')
            current_link = dest / 'drag-current.so'
            current_link.symlink_to(old_so.name)
            expected_target = (dest / 'drag-abc123-1700000200.so').resolve()

            events = []
            state = {'loaded': True, 'mapped': {old_so}}

            def fake_compile(_src, target):
                events.append('compile')
                target.write_bytes(b'new')

            def fake_unload(extra_candidates=()):
                events.append(('unload', active_file.read_text().strip(), list(extra_candidates)))
                state['loaded'] = False
                state['mapped'] = set()

            def fake_run(cmd, **kwargs):
                if cmd[:3] == ['hyprctl', 'plugin', 'load']:
                    events.append(('load', cmd[3]))
                    state['loaded'] = True
                    state['mapped'] = {Path(cmd[3])}

            with patch.multiple(
                ensure_drag,
                DEST=dest,
                SETTINGS=settings,
                CURRENT_LINK=current_link,
                ACTIVE_PATH_FILE=active_file,
            ), \
                 patch.object(ensure_drag, 'hyprland_commit', return_value='abc123'), \
                 patch.object(ensure_drag, 'compile_plugin', side_effect=fake_compile), \
                 patch.object(ensure_drag, 'loaded_count', side_effect=lambda: 1 if state['loaded'] else 0), \
                 patch.object(ensure_drag, 'mapped_drag_paths', side_effect=lambda: set(state['mapped'])), \
                 patch.object(ensure_drag, 'all_mapped_drag_paths', side_effect=lambda: set(state['mapped'])), \
                 patch.object(ensure_drag, 'unload_if_loaded', side_effect=fake_unload), \
                 patch.object(ensure_drag.subprocess, 'run', side_effect=fake_run):
                res = ensure_drag.ensure()

            self.assertEqual(res['status'], 'rebuilt')
            self.assertTrue(res['loaded'])
            self.assertEqual(res['path'], str(expected_target))
            # drag-active.path must already point to expected_target when unload runs
            unload_event = [e for e in events if isinstance(e, tuple) and e[0] == 'unload'][0]
            self.assertEqual(unload_event[1], str(expected_target))
            self.assertIn(old_so, unload_event[2])
            self.assertEqual(events[-1], ('load', str(expected_target)))
            self.assertFalse(old_so.exists())

    def test_reloads_when_target_exists_but_different_so_is_mapped(self):
        with tempfile.TemporaryDirectory() as temp:
            dest, src, settings = self._setup_env(temp)
            old_so = (dest / 'drag-abc123-1700000100.so').resolve()
            old_so.write_bytes(b'old')
            target_so = (dest / 'drag-abc123-1700000200.so').resolve()
            target_so.write_bytes(b'new')
            active_file = dest / 'drag-active.path'
            active_file.write_text(str(old_so) + '\n')
            current_link = dest / 'drag-current.so'
            current_link.symlink_to(old_so.name)

            events = []
            state = {'loaded': True, 'mapped': {old_so}}

            def fake_unload(extra_candidates=()):
                events.append(('unload', active_file.read_text().strip(), list(extra_candidates)))
                state['loaded'] = False
                state['mapped'] = set()

            def fake_run(cmd, **kwargs):
                if cmd[:3] == ['hyprctl', 'plugin', 'load']:
                    events.append(('load', cmd[3]))
                    state['loaded'] = True
                    state['mapped'] = {Path(cmd[3])}

            with patch.multiple(
                ensure_drag,
                DEST=dest,
                SETTINGS=settings,
                CURRENT_LINK=current_link,
                ACTIVE_PATH_FILE=active_file,
            ), \
                 patch.object(ensure_drag, 'hyprland_commit', return_value='abc123'), \
                 patch.object(ensure_drag, 'compile_plugin', side_effect=AssertionError('should not compile')), \
                 patch.object(ensure_drag, 'loaded_count', side_effect=lambda: 1 if state['loaded'] else 0), \
                 patch.object(ensure_drag, 'mapped_drag_paths', side_effect=lambda: set(state['mapped'])), \
                 patch.object(ensure_drag, 'all_mapped_drag_paths', side_effect=lambda: set(state['mapped'])), \
                 patch.object(ensure_drag, 'unload_if_loaded', side_effect=fake_unload), \
                 patch.object(ensure_drag.subprocess, 'run', side_effect=fake_run):
                res = ensure_drag.ensure()

            self.assertEqual(res['status'], 'ready')
            self.assertTrue(res['loaded'])
            self.assertEqual(events[0][0], 'unload')
            self.assertEqual(events[0][1], str(target_so))
            self.assertEqual(events[1], ('load', str(target_so)))
            self.assertFalse(old_so.exists())

    def test_noop_when_target_already_mapped_and_loaded(self):
        with tempfile.TemporaryDirectory() as temp:
            dest, src, settings = self._setup_env(temp)
            target_so = (dest / 'drag-abc123-1700000200.so').resolve()
            target_so.write_bytes(b'new')
            active_file = dest / 'drag-active.path'
            active_file.write_text(str(target_so) + '\n')
            current_link = dest / 'drag-current.so'
            current_link.symlink_to(target_so.name)

            with patch.multiple(
                ensure_drag,
                DEST=dest,
                SETTINGS=settings,
                CURRENT_LINK=current_link,
                ACTIVE_PATH_FILE=active_file,
            ), \
                 patch.object(ensure_drag, 'hyprland_commit', return_value='abc123'), \
                 patch.object(ensure_drag, 'loaded_count', return_value=1), \
                 patch.object(ensure_drag, 'mapped_drag_paths', return_value={target_so}), \
                 patch.object(ensure_drag, 'all_mapped_drag_paths', return_value={target_so}), \
                 patch.object(ensure_drag, 'unload_if_loaded', side_effect=AssertionError('should not unload')), \
                 patch.object(ensure_drag.subprocess, 'run', side_effect=AssertionError('should not load')):
                res = ensure_drag.ensure()

            self.assertEqual(res['status'], 'ready')
            self.assertTrue(res['loaded'])

    def test_prune_old_keeps_still_mapped_so(self):
        with tempfile.TemporaryDirectory() as temp:
            dest, src, settings = self._setup_env(temp)
            mapped_old = (dest / 'drag-abc123-1700000100.so').resolve()
            unmapped_old = (dest / 'drag-abc123-1700000050.so').resolve()
            keep_so = (dest / 'drag-abc123-1700000200.so').resolve()
            for f in (mapped_old, unmapped_old, keep_so):
                f.write_bytes(b'so')
            current_link = dest / 'drag-current.so'
            current_link.symlink_to(keep_so.name)

            with patch.multiple(ensure_drag, DEST=dest, CURRENT_LINK=current_link), \
                 patch.object(ensure_drag, 'all_mapped_drag_paths', return_value={mapped_old}):
                ensure_drag.prune_old(keep_so)

            self.assertTrue(mapped_old.exists())
            self.assertTrue(keep_so.exists())
            self.assertFalse(unmapped_old.exists())

    def test_parse_proc_maps_including_deleted(self):
        with tempfile.TemporaryDirectory() as temp:
            dest = Path(temp).resolve()
            maps_file = dest / 'fake_maps'
            so_a = dest / 'drag-abc123-100.so'
            so_b = dest / 'drag-abc123-200.so'
            maps_file.write_text(
                f'7f00-7f01 r--p 0000 00:1f 1 {so_a}\n'
                f'7f01-7f02 r-xp 0000 00:1f 2 {so_b} (deleted)\n'
                '7f02-7f03 r--p 0000 00:1f 3 /usr/lib/libc.so.6\n'
            )
            with patch.multiple(ensure_drag, DEST=dest), \
                 patch.object(Path, 'read_text', return_value=maps_file.read_text()):
                got = ensure_drag._mapped_drag_paths_for_pid(999999)
            self.assertEqual(got, {so_a, so_b})
