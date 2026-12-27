#!/usr/bin/env python3
"""Install/remove user-owned integration; never change keybindings."""
import argparse
import json
from datetime import datetime
import os
from pathlib import Path
import shutil
import subprocess

ROOT = Path(__file__).resolve().parent
HOME = Path.home()
DEST = HOME / '.local/share/omarchy-floating-controls'
CONFIG = HOME / '.config/hypr/hyprland.lua'
MODULE = HOME / '.config/hypr/floating-controls.lua'
TITLEBARS = Path('/usr/lib/omarchy-hyprland-titlebars/titlebars.so')
LINE = 'require("hypr.floating-controls")'
LEGACY = 'require("hypr.titlebar-style")'
ANCHOR = 'require("default.hypr.toggles")'
MODES = ('both', 'workspace', 'halves', 'none')
TILE_BUTTONS = ('tile', 'picker', 'hide')


def default_layout_file():
    state = Path(os.environ.get('XDG_STATE_HOME') or HOME / '.local/state')
    return state / 'omarchy/workspace-layouts/default.lua'


def read_default_floating():
    path = default_layout_file()
    if not path.is_file():
        return False
    try:
        text = path.read_text()
    except OSError:
        return False
    return 'default = "floating"' in text


def read_settings():
    path = DEST / 'settings.json'
    saved = json.loads(path.read_text()) if path.exists() else {'mode': 'both'}
    mode = saved.get('mode', 'both')
    if mode not in MODES:
        raise ValueError('Invalid Floating Controls mode.')
    tile_button = saved.get('tile_button', 'tile')
    if tile_button not in TILE_BUTTONS:
        raise ValueError('Invalid Floating Controls tile_button.')
    return {
        'mode': mode,
        'chrome_titlebar': saved.get('chrome_titlebar') is True,
        'tile_button': tile_button,
        'drag_snap': saved.get('drag_snap') is True,
        'top_picker': saved.get('top_picker', True) is not False,
        'snap_assist': saved.get('snap_assist') is True,
        'magnetic_snap': saved.get('magnetic_snap') is True,
        'default_floating': read_default_floating(),
    }


def edit(text, uninstall=False, migrate=False):
    lines = text.splitlines(keepends=True)
    lines = [line for line in lines if line.strip() != LINE]
    if uninstall:
        return ''.join(lines)
    if migrate:
        lines = [line for line in lines if line.strip() != LEGACY]
    elif any(line.strip() == LEGACY for line in lines):
        raise ValueError('Existing personal titlebar customization: use --migrate-personal after review.')
    indices = [i for i, line in enumerate(lines) if line.strip() == ANCHOR]
    if len(indices) != 1:
        raise ValueError('Expected one Omarchy toggles import; refusing to guess insertion point.')
    lines.insert(indices[0], LINE + '\n')
    return ''.join(lines)


def notify_service():
    if shutil.which('omarchy-shell'):
        subprocess.run(
            ['omarchy-shell', 'floating-controls', 'reload'],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )


def sync_drag_helper(enable):
    helper = DEST / 'bin/floating-controls-ensure-drag'
    if not helper.is_file():
        return
    cmd = ['python3', str(helper)]
    if not enable:
        cmd.append('--unload')
    proc = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    if proc.returncode != 0 and enable:
        detail = (proc.stderr or proc.stdout or '').strip()
        raise RuntimeError(detail or 'Could not build drag-to-snap helper.')


def apply_default_floating(want_floating):
    current = read_default_floating()
    if want_floating == current:
        return
    cmd = shutil.which('omarchy-hyprland-workspace-layout-default')
    if not cmd:
        raise RuntimeError('omarchy-hyprland-workspace-layout-default not found.')
    subprocess.run([cmd, 'floating' if want_floating else 'dwindle'], check=True)


def write_atomic(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_name(f'.{path.name}.{os.getpid()}.tmp')
    try:
        if isinstance(data, bytes):
            tmp.write_bytes(data)
        else:
            tmp.write_text(data)
        os.replace(tmp, path)
    except Exception:
        tmp.unlink(missing_ok=True)
        raise


def sync_runtime_files():
    if ROOT == DEST:
        return
    DEST.mkdir(parents=True, exist_ok=True)
    for name in ('bin', 'hypr', 'hypr-plugin'):
        src_dir = ROOT / name
        if not src_dir.is_dir():
            continue
        for src_path in src_dir.rglob('*'):
            if src_path.is_dir():
                continue
            dst_path = DEST / src_path.relative_to(ROOT)
            dst_path.parent.mkdir(parents=True, exist_ok=True)
            if dst_path.is_file():
                try:
                    if (
                        dst_path.read_bytes() == src_path.read_bytes()
                        and (dst_path.stat().st_mode & 0o777) == (src_path.stat().st_mode & 0o777)
                    ):
                        continue
                except OSError:
                    pass
            tmp = dst_path.with_name(f'.{dst_path.name}.{os.getpid()}.tmp')
            try:
                shutil.copy2(src_path, tmp)
                os.replace(tmp, dst_path)
            except Exception:
                tmp.unlink(missing_ok=True)
                raise


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('action', choices=['install', 'uninstall', 'status'])
    parser.add_argument('--migrate-personal', action='store_true')
    parser.add_argument('--mode', choices=MODES)
    parser.add_argument('--chrome-titlebar', action=argparse.BooleanOptionalAction)
    parser.add_argument('--tile-button', choices=TILE_BUTTONS)
    parser.add_argument('--drag-snap', action=argparse.BooleanOptionalAction)
    parser.add_argument('--top-picker', action=argparse.BooleanOptionalAction)
    parser.add_argument('--snap-assist', action=argparse.BooleanOptionalAction)
    parser.add_argument('--magnetic-snap', action=argparse.BooleanOptionalAction)
    parser.add_argument('--default-floating', action=argparse.BooleanOptionalAction)
    parser.add_argument('--json', action='store_true')
    args = parser.parse_args()
    old = CONFIG.read_text()
    if args.action == 'status':
        active = any(line.strip() == LINE for line in old.splitlines())
        linked = MODULE.is_symlink() and MODULE.resolve() == DEST / 'hypr/floating-controls.lua'
        installed = active and linked and MODULE.is_file()
        print(json.dumps({'installed': installed, **read_settings()}) if args.json
              else 'installed' if installed else 'not-installed')
        return
    settings = DEST / 'settings.json'
    previous_settings = settings.read_bytes() if settings.exists() else None
    previous_drag_snap = False
    if previous_settings is not None:
        try:
            previous_drag_snap = json.loads(previous_settings.decode()).get('drag_snap') is True
        except (ValueError, UnicodeDecodeError):
            previous_drag_snap = False
    new = edit(old, args.action == 'uninstall', args.migrate_personal)
    selection = None
    if args.action == 'install':
        selection = read_settings()
        selection.pop('default_floating', None)
        if args.mode is not None:
            selection['mode'] = args.mode
        if args.chrome_titlebar is not None:
            selection['chrome_titlebar'] = args.chrome_titlebar
        if args.tile_button is not None:
            selection['tile_button'] = args.tile_button
        if args.drag_snap is not None:
            selection['drag_snap'] = args.drag_snap
        if args.top_picker is not None:
            selection['top_picker'] = args.top_picker
        if args.snap_assist is not None:
            selection['snap_assist'] = args.snap_assist
        if args.magnetic_snap is not None:
            selection['magnetic_snap'] = args.magnetic_snap
        if not TITLEBARS.exists():
            raise SystemExit('Omarchy native titlebars are required.')
        if MODULE.exists() and not MODULE.is_symlink():
            raise SystemExit('Refusing to replace an existing floating-controls.lua file.')
        if MODULE.is_symlink() and MODULE.resolve() != DEST / 'hypr/floating-controls.lua':
            raise SystemExit('Refusing to replace another plugin’s symlink.')
        sync_runtime_files()
        if not MODULE.is_symlink():
            MODULE.symlink_to(DEST / 'hypr/floating-controls.lua')
        write_atomic(settings, json.dumps(selection) + '\n')
    config_changed = new != old
    backup = None
    config_written = False
    drag_synced = False
    reload_attempted = False
    try:
        # Sync drag helper before touching hyprland.lua so Hyprland's inotify
        # watcher cannot trigger a config reload while ensure-drag is running.
        if args.action == 'install' and selection is not None:
            sync_drag_helper(bool(selection.get('drag_snap')))
            drag_synced = True
        elif args.action == 'uninstall':
            sync_drag_helper(False)
            drag_synced = True
        if config_changed:
            backup = CONFIG.with_name('hyprland.lua.backup-floating-controls-' + datetime.now().strftime('%Y%m%d-%H%M%S-%f'))
            shutil.copy2(CONFIG, backup)
            CONFIG.write_text(new)
            config_written = True
        reload_attempted = True
        subprocess.run(['hyprctl', 'reload'], check=True)
        errors = subprocess.check_output(['hyprctl', 'configerrors'], text=True).strip()
        if errors:
            raise RuntimeError(errors)
        if args.action == 'install' and args.default_floating is not None:
            apply_default_floating(args.default_floating)
    except (OSError, subprocess.CalledProcessError, RuntimeError) as error:
        if config_written:
            CONFIG.write_text(old)
        if args.action == 'install':
            if previous_settings is None:
                settings.unlink(missing_ok=True)
            else:
                write_atomic(settings, previous_settings)
            if drag_synced and previous_drag_snap != bool(selection and selection.get('drag_snap')):
                try:
                    sync_drag_helper(previous_drag_snap)
                except (OSError, subprocess.CalledProcessError, RuntimeError):
                    pass
        if config_written or reload_attempted:
            try:
                subprocess.run(['hyprctl', 'reload'], check=True)
            except (OSError, subprocess.CalledProcessError):
                backup_note = f' Backup: {backup}' if backup is not None else ''
                raise SystemExit('Configuration restored from memory; reload failed.' + backup_note) from error
        raise SystemExit('Configuration rolled back: ' + str(error)) from error
    if args.action == 'uninstall' and MODULE.is_symlink() and MODULE.resolve() == DEST / 'hypr/floating-controls.lua':
        MODULE.unlink()
    notify_service()
    if backup is not None:
        print(f'{args.action}: complete. Config backup: {backup}')
    else:
        print(f'{args.action}: complete.')


if __name__ == '__main__':
    main()
