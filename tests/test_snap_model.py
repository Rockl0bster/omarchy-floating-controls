import json
from pathlib import Path
import shutil
import subprocess
import unittest

ROOT = Path(__file__).resolve().parent.parent
SNAP_MODEL = ROOT / 'SnapModel.js'


@unittest.skipUnless(shutil.which('node'), 'Node.js required to test SnapModel.js')
class SnapModelTests(unittest.TestCase):
    def run_js(self, expr):
        source = SNAP_MODEL.read_text().replace('.pragma library', '')
        script = source + '\nconsole.log(JSON.stringify((() => { ' + expr + ' })()));\n'
        out = subprocess.check_output(['node', '-'], input=script, text=True)
        return json.loads(out)

    def test_work_area_handles_scaling_and_rotation(self):
        landscape = self.run_js(
            'return workArea({ x: 0, y: 0, width: 2880, height: 1800, scale: 2, transform: 0, reserved: [0, 32, 0, 0] });'
        )
        self.assertEqual(landscape, {'x': 0, 'y': 32, 'width': 1440, 'height': 868})

        portrait = self.run_js(
            'return workArea({ x: 1440, y: 0, width: 2560, height: 1440, scale: 1, transform: 1, reserved: [0, 30, 0, 0] });'
        )
        self.assertEqual(portrait, {'x': 1440, 'y': 30, 'width': 1440, 'height': 2530})

    def test_snap_rects_cover_odd_width_without_gaps(self):
        res = self.run_js('''
            const a = { x: 10, y: 40, width: 1001, height: 701 };
            return {
                left: snapRect(a, "left"),
                right: snapRect(a, "right"),
                t1: snapRect(a, "left-third"),
                t2: snapRect(a, "center-third"),
                t3: snapRect(a, "right-third"),
                tl: snapRect(a, "top-left"),
                br: snapRect(a, "bottom-right"),
            };
        ''')
        self.assertEqual(res['left']['width'] + res['right']['width'], 1001)
        self.assertEqual(res['right']['x'], res['left']['x'] + res['left']['width'])
        self.assertEqual(res['t1']['width'] + res['t2']['width'] + res['t3']['width'], 1001)
        self.assertEqual(res['tl']['height'] + res['br']['height'], 701)

    def test_zone_from_cursor_and_picker_hit(self):
        res = self.run_js('''
            const a = { x: 0, y: 30, width: 1440, height: 870 };
            const cells = pickerCells({ x: 400, y: 44, width: 640, height: 150 });
            const first = cells[0];
            return {
                tl: zoneFromCursor(a, 5, 35, 32),
                tr: zoneFromCursor(a, 1435, 35, 32),
                bl: zoneFromCursor(a, 5, 895, 32),
                br: zoneFromCursor(a, 1435, 895, 32),
                top: zoneFromCursor(a, 700, 35, 32),
                left: zoneFromCursor(a, 5, 450, 32),
                right: zoneFromCursor(a, 1435, 450, 32),
                mid: zoneFromCursor(a, 700, 450, 32),
                cellCount: cells.length,
                hitFirst: pickerCellAt(cells, first.x + 2, first.y + 2),
            };
        ''')
        self.assertEqual(res['tl'], 'top-left')
        self.assertEqual(res['tr'], 'top-right')
        self.assertEqual(res['bl'], 'bottom-left')
        self.assertEqual(res['br'], 'bottom-right')
        self.assertEqual(res['top'], 'top')
        self.assertEqual(res['left'], 'left')
        self.assertEqual(res['right'], 'right')
        self.assertIsNone(res['mid'])
        self.assertEqual(res['cellCount'], 14)
        self.assertEqual(res['hitFirst']['zone'], 'left')

    def test_parse_drag_and_floating_workspace_filtering(self):
        res = self.run_js('''
            return {
                start: parseDrag("floating-controls,drag-start,0x12ab"),
                end: parseDrag("floating-controls,drag-end"),
                other: parseDrag("bassnap,drag-start,0x12ab"),
                bad: parseDrag("floating-controls,drag-start,nothex"),
                floatingOk: isFloatingWorkspaceWindow({ floating: true, tags: ["omarchy-floating-workspace"] }),
                floatingStar: isFloatingWorkspaceWindow({ floating: true, tags: ["omarchy-floating-workspace*"] }),
                tiledNo: isFloatingWorkspaceWindow({ floating: false, tags: ["omarchy-floating-workspace"] }),
                untaggedNo: isFloatingWorkspaceWindow({ floating: true, tags: ["omarchy-titlebar*"] }),
            };
        ''')
        self.assertEqual(res['start'], {'phase': 'start', 'address': '0x12ab'})
        self.assertEqual(res['end'], {'phase': 'end', 'address': ''})
        self.assertIsNone(res['other'])
        self.assertIsNone(res['bad'])
        self.assertTrue(res['floatingOk'])
        self.assertTrue(res['floatingStar'])
        self.assertFalse(res['tiledNo'])
        self.assertFalse(res['untaggedNo'])

    def test_assist_plan_filters_to_floating_workspace_candidates(self):
        res = self.run_js('''
            const area = { x: 0, y: 30, width: 1440, height: 870 };
            const clients = [
                { address: "0x1", floating: true, tags: ["omarchy-floating-workspace"], workspace: { name: "1" }, at: [2, 62], size: [716, 836], title: "Snapped", class: "foot", focusHistoryID: 0 },
                { address: "0x2", floating: true, tags: ["omarchy-floating-workspace"], workspace: { name: "1" }, at: [100, 100], size: [600, 500], title: "Candidate", class: "chrome", focusHistoryID: 1 },
                { address: "0x3", floating: false, tags: [], workspace: { name: "1" }, at: [0, 30], size: [500, 500], title: "Tiled", class: "code", focusHistoryID: 2 },
            ];
            return assistPlan(area, "left", 0, "0x1", clients, "1", {}, [2, 32, 2, 2]);
        ''')
        self.assertEqual([z['zone'] for z in res['zones']], ['right'])
        self.assertEqual([c['address'] for c in res['candidates']], ['0x2'])
