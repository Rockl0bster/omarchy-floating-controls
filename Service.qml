// Floating Controls background service: drag-to-edge snapping, clickable
// layout picker, Snap Assist, and automatic drag helper rebuilds after
// Hyprland updates.
// Overlay, layout picker, and Snap Assist architecture adapted from BassSnap
// (https://github.com/iamMrBass/BassSnap, MIT License).
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "SnapModel.js" as Snap

Item {
  id: root

  property var shell: null
  property var manifest: null

  readonly property string home: Quickshell.env("HOME") || ""
  readonly property string runtimeDir: home + "/.local/share/omarchy-floating-controls"
  readonly property string settingsPath: runtimeDir + "/settings.json"
  readonly property string pluginDir: decodeURIComponent(Qt.resolvedUrl(".").toString().replace(/^file:\/\//, "").replace(/\/$/, ""))

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  // -------------------------------------------------------------- settings
  property bool dragSnapEnabled: false
  property bool topPickerEnabled: true
  property bool snapAssistEnabled: false
  property string dragHelperStatus: "idle"
  property string dragHelperError: ""

  // ---------------------------------------------------------------- config
  property int edgeThreshold: 32
  property int pollMs: 16
  readonly property int pickerWidth: area ? Math.round(Math.min(Math.max(area.width * 0.34, 420), 720)) : 560
  readonly property int pickerHeight: Math.round(pickerWidth * 0.24)
  property int pickerTopMargin: 14

  // ------------------------------------------------------------ drag state
  property bool dragging: false
  property bool arming: false
  property int armGeneration: 0
  property string dragAddress: ""
  property var dragWindow: null
  property var monitors: []
  property var area: null
  property string screenName: ""
  property real cursorX: 0
  property real cursorY: 0
  property string hoverZone: ""
  property bool pickerOpen: false
  property string pickerZone: ""
  property var pickerCells: []
  property int pickerLayout: -1
  property var previewRect: null
  readonly property bool dragOverlayVisible: dragging && (previewRect !== null || pickerOpen)

  // ---------------------------------------------------- click picker state
  property bool clickPickerOpen: false
  property string clickPickerAddress: ""
  property var clickPickerWindow: null
  property var clickPickerArea: null
  property string clickPickerScreen: ""
  property var clickPickerCells: []
  property string clickPickerHoverZone: ""
  property int clickPickerHoverLayout: -1
  property var clickPickerPreviewRect: null
  readonly property int clickPickerWidth: clickPickerArea ? Math.round(Math.min(Math.max(clickPickerArea.width * 0.36, 440), 740)) : 580
  readonly property int clickPickerHeight: Math.round(clickPickerWidth * 0.24)

  // ----------------------------------------------------- snap assist state
  property var assist: null
  property var assistView: null
  property var assistAllZones: []
  property var assistTileRect: null
  property string assistHover: ""
  property int assistGeneration: 0
  property bool assistFresh: false
  ListModel { id: assistModel }

  onAssistChanged: {
    if (!assist) return
    var fresh = assistFresh
    assistFresh = false
    assistView = assist
    if (fresh) {
      assistAllZones = assist.zones.slice()
      assistModel.clear()
      for (var i = 0; i < assist.candidates.length; i++) {
        var c = assist.candidates[i]
        assistModel.append({
          address: c.address,
          title: c.title,
          appClass: c.class,
          aspect: c.size[1] > 0 ? c.size[0] / c.size[1] : 1.6
        })
      }
      assistTileRect = assist.zones[0].rect
      tileSwap.stop()
      tileLayer.opacity = 1
      return
    }
    tileSwap.restart()
  }

  function assistApplyTiles() {
    if (!assist) return
    assistTileRect = assist.zones[0].rect
    var keep = ({})
    for (var k = 0; k < assist.candidates.length; k++) keep[assist.candidates[k].address] = true
    for (var r = assistModel.count - 1; r >= 0; r--) {
      if (!keep[assistModel.get(r).address]) assistModel.remove(r)
    }
  }

  readonly property int assistHeader: Style.space(34)
  readonly property int assistInner: Style.space(10)
  readonly property var assistTiles: {
    if (!assistView || !assistTileRect) return []
    var a = assistView.area
    var aspects = []
    for (var i = 0; i < assistModel.count; i++) aspects.push(assistModel.get(i).aspect)
    return Snap.assistFlow(assistTileRect, aspects, {
      pad: Math.round(a.height * 0.04),
      gap: Math.round(a.height * 0.012),
      header: assistHeader,
      inner: assistInner,
      maxPreview: Math.round(a.height * 0.24)
    })
  }

  // ----------------------------------------------------------------- trace
  property var trace: []
  function log(msg) {
    trace.push(msg)
    if (trace.length > 40) trace.shift()
    trace = trace.slice()
  }

  function zoneLabel(zone) {
    var key = "zone_" + String(zone || "").replace(/-/g, "_")
    var text = strings.t(key)
    var arrow = ({
      "left": "←", "right": "→", "top": "↑", "bottom": "↓",
      "top-left": "↖", "top-right": "↗", "bottom-left": "↙", "bottom-right": "↘",
      "left-third": "←", "right-third": "→", "center-third": "↔",
      "left-two-thirds": "←", "right-two-thirds": "→", "maximize": "⛶"
    })[zone] || "↔"
    return arrow + "  " + (text === key ? String(zone || "").replace(/-/g, " ") : text)
  }

  // --------------------------------------------------------------- hyprctl
  HyprQueue {
    id: hypr
    onNote: function(message) { root.log(message) }
  }
  function hyprJson(cmd, onDone) { hypr.query(cmd, onDone) }
  function dispatch(lua, opts) { hypr.dispatch(lua, opts) }

  // --------------------------------------------------------- settings sync
  Process {
    id: settingsReader
    command: ["python3", "-c",
      "import json, pathlib, sys; p = pathlib.Path(sys.argv[1]); print(p.read_text() if p.is_file() else '{}')",
      root.settingsPath]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          var s = JSON.parse(text || "{}")
          root.dragSnapEnabled = s.drag_snap === true
          root.topPickerEnabled = s.top_picker !== false
          root.snapAssistEnabled = s.snap_assist === true
          root.log("settings loaded drag=" + root.dragSnapEnabled + " topPicker=" + root.topPickerEnabled + " assist=" + root.snapAssistEnabled)
          if (root.dragSnapEnabled) root.ensureDragHelper()
        } catch (e) {
          root.log("settings parse error: " + e)
        }
      }
    }
  }

  function reloadSettings() {
    if (!settingsReader.running) settingsReader.running = true
  }

  // Automatically builds/reloads floating-controls-drag.so if Hyprland updated.
  Process {
    id: ensureDragProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          var res = JSON.parse(text || "{}")
          root.dragHelperStatus = String(res.status || "unknown")
          root.dragHelperError = String(res.error || "")
          root.log("drag helper: " + root.dragHelperStatus + (root.dragHelperError ? " (" + root.dragHelperError + ")" : ""))
        } catch (e) {
          root.dragHelperStatus = "unknown"
        }
      }
    }
  }

  function ensureDragHelper() {
    if (ensureDragProc.running) return
    var script = root.pluginDir + "/bin/floating-controls-ensure-drag"
    ensureDragProc.command = ["python3", script, "--json"]
    ensureDragProc.running = true
  }

  Component.onCompleted: reloadSettings()

  // -------------------------------------------------------------- geometry
  function pickerBoxFor(a, w, h) {
    if (!a) return null
    return {
      x: a.x + Math.round((a.width - w) / 2),
      y: a.y + pickerTopMargin,
      width: w,
      height: h
    }
  }

  function dragPickerBox() {
    return pickerBoxFor(area, pickerWidth, pickerHeight)
  }

  function clickPickerBox() {
    return pickerBoxFor(clickPickerArea, clickPickerWidth, clickPickerHeight)
  }

  function withDecorations(address, zoneRect, onReady) {
    hyprJson("fcdeco", function(deco) {
      var key = String(address || "")
      var ext = deco && (deco[key] || deco[key.toLowerCase()])
      if (Array.isArray(ext) && ext.length === 4) {
        onReady(Snap.insetRect(zoneRect, ext))
        return
      }
      // Fallback when fcdeco isn't loaded (e.g. click-only layout picker without C++).
      hyprJson(["getoption", "plugin:hyprbars:bar_height"], function(bh) {
        var barH = bh && Number(bh.int) > 0 ? Number(bh.int) : 30
        hyprJson(["getoption", "general:border_size"], function(bs) {
          var border = bs && Number(bs.int) >= 0 ? Number(bs.int) : 2
          onReady(Snap.insetRect(zoneRect, [border, barH + border, border, border]))
        })
      })
    })
  }

  function applySnap(address, zone, layoutIndex, targetArea, screen, triggerAssist) {
    var normAddr = "0x" + String(address || "").replace(/^0x/i, "")
    var rect = Snap.snapRect(targetArea, zone)
    if (!rect || !/^0x[0-9a-fA-F]+$/.test(normAddr)) return
    withDecorations(normAddr, rect, function(r) {
      var w = '"address:' + normAddr + '"'
      var cmds = [
        'dispatch hl.dsp.window.fullscreen({ mode = "maximized", action = "unset", window = ' + w + ' })',
        'dispatch hl.dsp.window.resize({ x = ' + r.width + ', y = ' + r.height + ', window = ' + w + ' })',
        'dispatch hl.dsp.window.move({ x = ' + r.x + ', y = ' + r.y + ', window = ' + w + ' })',
        'dispatch hl.dsp.window.alter_zorder({ mode = "top", window = ' + w + ' })',
        'dispatch hl.dsp.focus({ window = ' + w + ' })'
      ]
      root.log("snap " + normAddr + " -> " + zone + " (" + r.x + "," + r.y + " " + r.width + "x" + r.height + ")")
      root.dispatch(cmds.join("; "), { key: "win:" + normAddr })

      // Re-anchor right-aligned windows if Wayland enforced a larger min width.
      anchorVerify.address = normAddr
      anchorVerify.targetRect = r
      anchorVerify.zone = zone
      anchorVerify.zoneRect = rect
      anchorVerify.area = targetArea
      anchorVerify.restart()

      if (triggerAssist && root.snapAssistEnabled && zone !== "maximize") {
        assistDelay.pending = {
          addr: normAddr,
          zone: zone,
          layout: layoutIndex,
          area: targetArea,
          screenName: screen
        }
        assistDelay.restart()
      }
    })
  }

  Timer {
    id: anchorVerify
    interval: 140
    property string address: ""
    property var targetRect: null
    property string zone: ""
    property var zoneRect: null
    property var area: null
    onTriggered: {
      var addr = anchorVerify.address
      var tr = anchorVerify.targetRect
      var zr = anchorVerify.zoneRect
      var z = anchorVerify.zone
      if (!addr || !tr || !zr) return
      root.hyprJson("clients", function(clients) {
        if (!Array.isArray(clients)) return
        var c = null
        for (var i = 0; i < clients.length; i++) {
          if (String(clients[i].address).toLowerCase() === addr.toLowerCase()) { c = clients[i]; break }
        }
        if (!c || !c.floating) return
        var rightAligned = (z === "right" || z === "top-right" || z === "bottom-right" || z === "right-third" || z === "right-two-thirds")
        var actualW = c.size[0]
        if (rightAligned && actualW > tr.width + 2) {
          var rightBorder = Math.max(0, (zr.x + zr.width) - (tr.x + tr.width))
          var correctedX = Math.max(anchorVerify.area.x, (zr.x + zr.width) - rightBorder - actualW)
          if (Math.abs(c.at[0] - correctedX) > 2) {
            var w = '"address:' + addr + '"'
            root.dispatch('dispatch hl.dsp.window.move({ x = ' + Math.round(correctedX) + ', y = ' + tr.y + ', window = ' + w + ' })', { key: "anchor:" + addr })
          }
        }
      })
    }
  }

  // ------------------------------------------------------------------ drag
  function beginDrag(addrHint) {
    if (!dragSnapEnabled || dragging || arming) return
    closeAssist("drag")
    closeClickPicker()
    settle.stop()
    settle.generation += 1
    arming = true
    armGeneration += 1
    var gen = armGeneration
    function current() { return gen === root.armGeneration }
    function giveUp(why) {
      if (!current()) return
      root.arming = false
      root.log("drag ignored: " + why)
    }
    hyprJson("cursorpos", function(cur) {
      if (!current() || !cur) return giveUp("no cursor")
      hyprJson("monitors", function(mons) {
        if (!current() || !Array.isArray(mons)) return giveUp("no monitors")
        root.monitors = mons
        function arm(hit) {
          if (!current()) return
          if (!hit || !hit.address) return giveUp("no window")
          if (!Snap.isFloatingWorkspaceWindow(hit)) return giveUp("not floating workspace window")
          root.arming = false
          root.dragWindow = hit
          root.dragAddress = String(hit.address)
          root.cursorX = cur.x
          root.cursorY = cur.y
          root.dragging = true
          root.hoverZone = ""
          root.previewRect = null
          root.pickerOpen = false
          root.pickerZone = ""
          root.pickerLayout = -1
          poll.start()
        }
        if (addrHint) {
          root.hyprJson("clients", function(clients) {
            if (!current() || !Array.isArray(clients)) return giveUp("clients failed")
            for (var i = 0; i < clients.length; i++) {
              if (String(clients[i].address).toLowerCase() === addrHint.toLowerCase()) return arm(clients[i])
            }
            giveUp("client not found")
          })
          return
        }
        root.hyprJson("activewindow", arm)
      })
    })
  }

  property bool cursorQueryPending: false
  Timer {
    id: poll
    interval: root.pollMs
    repeat: true
    onTriggered: root.tick()
  }

  function tick() {
    if (!dragging || cursorQueryPending) return
    cursorQueryPending = true
    hyprJson("cursorpos", function(cur) {
      root.cursorQueryPending = false
      if (!cur || !root.dragging) return
      root.cursorX = cur.x
      root.cursorY = cur.y
      var mon = Snap.monitorAt(root.monitors, cur.x, cur.y)
      if (!mon) return
      root.screenName = String(mon.name || "")
      root.area = Snap.workArea(mon)
      if (!root.area) return

      var box = root.dragPickerBox()
      if (root.pickerOpen && box) {
        var cells = Snap.pickerCells(box)
        if (JSON.stringify(cells) !== JSON.stringify(root.pickerCells)) root.pickerCells = cells
        var cell = Snap.pickerCellAt(cells, cur.x, cur.y)
        var z = cell ? cell.zone : null
        root.pickerZone = z || ""
        root.pickerLayout = cell ? cell.layout : -1
        var insideBox = Snap.inRect(box, cur.x, cur.y)
        if (insideBox) {
          root.previewRect = z ? Snap.snapRect(root.area, z) : null
          root.hoverZone = z || ""
          return
        }
        if (cur.y > box.y + box.height + 48) root.pickerOpen = false
      }

      var zone = Snap.zoneFromCursor(root.area, cur.x, cur.y, root.edgeThreshold)
      if (zone === "top") {
        if (root.topPickerEnabled) {
          root.pickerOpen = true
          var nextCells = Snap.pickerCells(root.dragPickerBox())
          if (JSON.stringify(nextCells) !== JSON.stringify(root.pickerCells)) root.pickerCells = nextCells
          root.hoverZone = "maximize"
          root.previewRect = Snap.snapRect(root.area, "maximize")
        } else {
          root.hoverZone = "maximize"
          root.previewRect = Snap.snapRect(root.area, "maximize")
        }
        return
      }
      root.hoverZone = zone || ""
      root.previewRect = zone ? Snap.snapRect(root.area, zone) : null
    })
  }

  function endDrag() {
    if (arming) {
      armGeneration += 1
      arming = false
    }
    if (!dragging) return
    poll.stop()
    var zone = pickerOpen && pickerZone ? pickerZone : hoverZone
    var layout = pickerOpen && pickerZone ? pickerLayout : -1
    var addr = dragAddress
    var a = area
    var scr = screenName
    dragging = false
    pickerOpen = false
    previewRect = null
    hoverZone = ""
    pickerZone = ""
    pickerLayout = -1
    if (!zone || !addr || !a) return
    settle.zone = zone
    settle.layout = layout
    settle.addr = addr
    settle.area = a
    settle.screenName = scr
    settle.generation += 1
    settle.restart()
  }

  Timer {
    id: settle
    interval: 60
    property string zone: ""
    property int layout: -1
    property string addr: ""
    property var area: null
    property string screenName: ""
    property int generation: 0
    onTriggered: {
      root.applySnap(settle.addr, settle.zone, settle.layout, settle.area, settle.screenName, true)
    }
  }

  // -------------------------------------------------- clickable layout picker
  function openClickPicker(address) {
    var want = "0x" + String(address || "").replace(/^0x/i, "")
    if (!/^0x[0-9a-fA-F]+$/.test(want)) return
    closeAssist("picker")
    if (clickPickerOpen && clickPickerAddress.toLowerCase() === want.toLowerCase()) {
      closeClickPicker()
      return
    }
    hyprJson("monitors", function(mons) {
      if (!Array.isArray(mons)) return
      root.monitors = mons
      root.hyprJson("clients", function(clients) {
        if (!Array.isArray(clients)) return
        var hit = null
        for (var i = 0; i < clients.length; i++) {
          if (String(clients[i].address).toLowerCase() === want.toLowerCase()) { hit = clients[i]; break }
        }
        if (!hit || !Snap.isFloatingWorkspaceWindow(hit)) {
          root.log("picker ignored: not a floating workspace window (" + want + ")")
          return
        }
        var mon = null
        for (var m = 0; m < mons.length; m++) {
          if (mons[m].id === hit.monitor) { mon = mons[m]; break }
        }
        if (!mon) mon = mons[0]
        var a = Snap.workArea(mon)
        if (!a) return
        root.clickPickerAddress = String(hit.address)
        root.clickPickerWindow = hit
        root.clickPickerArea = a
        root.clickPickerScreen = String(mon.name || "")
        root.clickPickerHoverZone = ""
        root.clickPickerHoverLayout = -1
        root.clickPickerPreviewRect = null
        root.clickPickerCells = Snap.pickerCells(root.clickPickerBox())
        root.clickPickerOpen = true
        root.log("click picker opened for " + root.clickPickerAddress + " on " + root.clickPickerScreen)
      })
    })
  }

  function closeClickPicker() {
    clickPickerOpen = false
    clickPickerHoverZone = ""
    clickPickerHoverLayout = -1
    clickPickerPreviewRect = null
  }

  function chooseClickPickerZone(zone, layoutIndex) {
    var addr = clickPickerAddress
    var a = clickPickerArea
    var scr = clickPickerScreen
    closeClickPicker()
    if (!zone || !addr || !a) return
    applySnap(addr, zone, layoutIndex, a, scr, true)
  }

  // ----------------------------------------------------------- snap assist
  Timer {
    id: assistDelay
    interval: 110
    property var pending: null
    onTriggered: {
      var p = pending
      pending = null
      if (p) root.openAssist(p)
    }
  }

  function notifySnapped(address, zone) {
    if (!snapAssistEnabled) return
    var want = "0x" + String(address || "").replace(/^0x/i, "")
    if (!/^0x[0-9a-fA-F]+$/.test(want)) return
    hyprJson("monitors", function(mons) {
      if (!Array.isArray(mons)) return
      root.monitors = mons
      root.hyprJson("clients", function(clients) {
        if (!Array.isArray(clients)) return
        var hit = null
        for (var i = 0; i < clients.length; i++) {
          if (String(clients[i].address).toLowerCase() === want.toLowerCase()) { hit = clients[i]; break }
        }
        if (!hit || !Snap.isFloatingWorkspaceWindow(hit)) return
        var mon = null
        for (var m = 0; m < mons.length; m++) {
          if (mons[m].id === hit.monitor) { mon = mons[m]; break }
        }
        if (!mon) mon = mons[0]
        var a = Snap.workArea(mon)
        if (!a) return
        root.openAssist({ addr: String(hit.address), zone: zone, layout: -1, area: a, screenName: String(mon.name || "") })
      })
    })
  }

  function openAssist(p) {
    if (!snapAssistEnabled || dragging || arming || clickPickerOpen) return
    assistGeneration += 1
    var gen = assistGeneration
    hyprJson("clients", function(clients) {
      if (gen !== root.assistGeneration || !Array.isArray(clients)) return
      var ws = null
      for (var i = 0; i < clients.length; i++) {
        if (String(clients[i].address).toLowerCase() === String(p.addr).toLowerCase() && clients[i].workspace) {
          ws = String(clients[i].workspace.name)
          break
        }
      }
      if (ws === null) return
      root.hyprJson("fcdeco", function(deco) {
        if (gen !== root.assistGeneration || root.dragging || root.arming) return
        var plan = Snap.assistPlan(p.area, p.zone, p.layout, p.addr, clients, ws, deco || {}, [2, 32, 2, 2])
        if (!plan) return
        root.assistHover = ""
        root.assistFresh = true
        root.assist = {
          screenName: p.screenName,
          area: p.area,
          snapped: p.addr,
          zones: plan.zones,
          candidates: plan.candidates.slice(0, 16)
        }
        root.log("assist: " + plan.zones.length + " zone(s), " + plan.candidates.length + " candidate(s)")
      })
    })
  }

  Timer {
    id: assistDwell
    interval: 110
    property string zone: ""
    onTriggered: root.focusAssist(zone)
  }

  function assistPointer(x, y) {
    if (!assist) return
    var z = Snap.zoneAt(assist.zones, x, y)
    if (!z || z === assist.zones[0].zone) { assistDwell.stop(); return }
    if (assistDwell.running && assistDwell.zone === z) return
    assistDwell.zone = z
    assistDwell.restart()
  }

  function focusAssist(zone) {
    var a = assist
    if (!a || a.zones[0].zone === zone) return false
    var front = null, rest = []
    for (var i = 0; i < a.zones.length; i++) {
      if (a.zones[i].zone === zone) front = a.zones[i]
      else rest.push(a.zones[i])
    }
    if (!front) return false
    assistHover = ""
    assist = { screenName: a.screenName, area: a.area, snapped: a.snapped, zones: [front].concat(rest), candidates: a.candidates }
    return true
  }

  function closeAssist(why) {
    assistDwell.stop()
    assistDelay.stop()
    assistDelay.pending = null
    assistGeneration += 1
    if (!assist) return
    assist = null
    assistHover = ""
    root.log("assist closed: " + why)
  }

  function pickAssist(address) {
    var a = assist
    if (!a) return false
    var picked = null, rest = []
    for (var i = 0; i < a.candidates.length; i++) {
      if (a.candidates[i].address === address) picked = a.candidates[i]
      else rest.push(a.candidates[i])
    }
    if (!picked) return false
    var zone = a.zones[0]
    applySnap(address, zone.zone, -1, a.area, a.screenName, false)
    var zones = a.zones.slice(1)
    assistHover = ""
    if (zones.length && rest.length) {
      assist = { screenName: a.screenName, area: a.area, snapped: a.snapped, zones: zones, candidates: rest }
    } else {
      assist = null
      root.log("assist done")
    }
    return true
  }

  function assistForget(address) {
    var a = assist
    if (!a) return
    if (String(a.snapped).toLowerCase() === String(address).toLowerCase()) return closeAssist("snapped window closed")
    var rest = a.candidates.filter(function(c) { return String(c.address).toLowerCase() !== String(address).toLowerCase() })
    if (rest.length === a.candidates.length) return
    if (!rest.length) return closeAssist("no candidates left")
    assist = { screenName: a.screenName, area: a.area, snapped: a.snapped, zones: a.zones, candidates: rest }
  }

  function toplevelFor(address) {
    var want = String(address).replace(/^0x/i, "").toLowerCase()
    var list = Hyprland.toplevels ? Hyprland.toplevels.values : []
    for (var i = 0; i < list.length; i++) {
      if (String(list[i].address).replace(/^0x/i, "").toLowerCase() === want) return list[i].wayland || null
    }
    return null
  }

  function iconFor(appClass) {
    var entry = appClass ? DesktopEntries.heuristicLookup(appClass) : null
    var path = entry && entry.icon ? Quickshell.iconPath(entry.icon, true) : ""
    return path || Quickshell.iconPath("application-x-executable", true)
  }

  // --------------------------------------------------------------- socket2
  readonly property bool needSocket: dragSnapEnabled || snapAssistEnabled || clickPickerOpen

  Process {
    id: events
    command: [
      "setpriv", "--pdeathsig", "TERM",
      "socat", "-u",
      "UNIX-CONNECT:" + Quickshell.env("XDG_RUNTIME_DIR") + "/hypr/" + Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE") + "/.socket2.sock",
      "STDOUT"
    ]
    running: root.needSocket
    stdout: SplitParser {
      onRead: function(line) {
        var ev = Snap.parseEvent(line)
        if (!ev) return
        if (ev.name === "custom") {
          var drag = Snap.parseDrag(ev.data)
          if (!drag) return
          if (drag.phase === "start") root.beginDrag(drag.address)
          else root.endDrag()
        } else if (ev.name === "closewindow") {
          var closed = "0x" + ev.data
          if (root.dragging && ev.data.toLowerCase() === root.dragAddress.replace(/^0x/i, "").toLowerCase()) root.endDrag()
          if (root.clickPickerOpen && ev.data.toLowerCase() === root.clickPickerAddress.replace(/^0x/i, "").toLowerCase()) root.closeClickPicker()
          root.assistForget(closed)
        } else if (ev.name === "configreloaded") {
          if (root.dragSnapEnabled) root.ensureDragHelper()
        } else if (ev.name === "workspace" || ev.name === "activespecial") {
          if (root.assist) root.closeAssist("workspace changed")
          if (root.clickPickerOpen) root.closeClickPicker()
        }
      }
    }
    onExited: if (root.needSocket) eventsRestart.restart()
  }

  Timer {
    id: eventsRestart
    interval: 1000
    onTriggered: if (root.needSocket) events.running = true
  }

  // ------------------------------------------------------------------- IPC
  // `omarchy-shell floating-controls <method> [args...]`
  IpcHandler {
    target: "floating-controls"
    function ping(): string { return "ok" }
    function reload(): string { root.reloadSettings(); return "ok" }
    function picker(address: string): string { root.openClickPicker(address); return "ok" }
    function snapped(address: string, zone: string): string { root.notifySnapped(address, zone); return "ok" }
    function assistDismiss(): string { root.closeAssist("ipc"); return "ok" }
    function state(): string {
      return JSON.stringify({
        dragSnap: root.dragSnapEnabled,
        topPicker: root.topPickerEnabled,
        snapAssist: root.snapAssistEnabled,
        dragHelper: root.dragHelperStatus,
        dragHelperError: root.dragHelperError,
        dragging: root.dragging,
        clickPickerOpen: root.clickPickerOpen,
        assistOpen: root.assist !== null,
        hypr: hypr.stats(),
        trace: root.trace
      })
    }
  }

  // ----------------------------------------------------- drag snap overlay
  Variants {
    model: Quickshell.screens
    PanelWindow {
      id: dragOverlay
      required property var modelData
      screen: modelData
      readonly property bool mine: root.dragOverlayVisible && String(modelData.name) === root.screenName
      visible: mine || dragOutline.opacity > 0.001 || dragCard.opacity > 0.001
      anchors { top: true; bottom: true; left: true; right: true }
      color: "transparent"
      exclusionMode: ExclusionMode.Ignore
      WlrLayershell.namespace: "floating-controls-snap"
      WlrLayershell.layer: WlrLayer.Overlay
      WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
      mask: Region {}

      readonly property real ox: modelData.x
      readonly property real oy: modelData.y

      Rectangle {
        id: dragOutline
        property var retainedRect: ({ x: 0, y: 0, width: 0, height: 0 })
        property string retainedZone: ""
        Connections {
          target: root
          function onPreviewRectChanged() {
            if (root.previewRect) {
              dragOutline.retainedRect = root.previewRect
              dragOutline.retainedZone = root.hoverZone
            }
          }
        }
        opacity: dragOverlay.mine && root.previewRect !== null ? 1 : 0
        visible: opacity > 0.001
        Behavior on opacity { NumberAnimation { duration: Style.duration(150); easing.type: Easing.OutCubic } }
        x: retainedRect.x - dragOverlay.ox + 6
        y: retainedRect.y - dragOverlay.oy + 6
        width: Math.max(0, retainedRect.width - 12)
        height: Math.max(0, retainedRect.height - 12)
        radius: Style.cornerRadius
        color: Util.alpha(Commons.Color.accent, 0.20)
        border.color: Commons.Color.accent
        border.width: 2
        Behavior on x { NumberAnimation { duration: Style.duration(200); easing.type: Easing.OutCubic } }
        Behavior on y { NumberAnimation { duration: Style.duration(200); easing.type: Easing.OutCubic } }
        Behavior on width { NumberAnimation { duration: Style.duration(200); easing.type: Easing.OutCubic } }
        Behavior on height { NumberAnimation { duration: Style.duration(200); easing.type: Easing.OutCubic } }

        Rectangle {
          anchors.fill: parent
          anchors.margins: 6
          radius: Math.max(0, parent.radius - 6)
          color: "transparent"
          border.color: Util.alpha(Commons.Color.foreground, 0.18)
          border.width: 2
        }

        Rectangle {
          anchors.centerIn: parent
          width: dragLabel.implicitWidth + Style.space(36)
          height: dragLabel.implicitHeight + Style.space(20)
          radius: Style.cornerRadius
          color: Util.alpha(Commons.Color.background, 0.92)
          border.color: Commons.Color.accent
          border.width: 2
          Text {
            id: dragLabel
            anchors.centerIn: parent
            textFormat: Text.PlainText
            text: root.zoneLabel(dragOutline.retainedZone)
            color: Commons.Color.foreground
            font.family: Style.font.family
            font.pixelSize: Style.font.title
            font.weight: Font.DemiBold
          }
        }
      }

      Rectangle {
        id: dragCard
        visible: opacity > 0.001
        readonly property var box: root.dragPickerBox()
        x: box ? box.x - dragOverlay.ox : 0
        y: box ? box.y - dragOverlay.oy : 0
        width: box ? box.width : 0
        height: box ? box.height : 0
        radius: Style.cornerRadius
        color: Util.alpha(Commons.Color.popups.background, 0.97)
        border.color: Commons.Color.popups.border
        border.width: 1
        opacity: dragOverlay.mine && root.pickerOpen ? 1 : 0
        transform: Translate { y: (1 - dragCard.opacity) * -10 }
        Behavior on opacity { NumberAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic } }

        Repeater {
          model: root.pickerCells
          Rectangle {
            required property var modelData
            readonly property bool hot: root.pickerZone === modelData.zone && root.pickerLayout === modelData.layout
            readonly property bool sameLayout: root.pickerLayout === modelData.layout
            x: dragCard.box ? modelData.x - dragCard.box.x : 0
            y: dragCard.box ? modelData.y - dragCard.box.y : 0
            width: modelData.width
            height: modelData.height
            radius: Math.max(4, Style.cornerRadius - 4)
            color: hot ? Util.alpha(Commons.Color.accent, 0.78)
              : sameLayout ? Util.alpha(Commons.Color.popups.text, 0.16)
              : Util.alpha(Commons.Color.popups.text, 0.08)
            border.color: hot ? Commons.Color.accent : Util.alpha(Commons.Color.popups.text, 0.22)
            border.width: hot ? 2 : 1
            Behavior on color { ColorAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic } }
          }
        }
      }
    }
  }

  // ------------------------------------------------ clickable layout picker
  Variants {
    model: Quickshell.screens
    PanelWindow {
      id: clickPickerWin
      required property var modelData
      screen: modelData
      readonly property bool mine: root.clickPickerOpen && String(modelData.name) === root.clickPickerScreen
      visible: mine || clickCard.opacity > 0.001
      anchors { top: true; bottom: true; left: true; right: true }
      color: "transparent"
      exclusionMode: ExclusionMode.Ignore
      WlrLayershell.namespace: "floating-controls-picker"
      WlrLayershell.layer: WlrLayer.Overlay
      WlrLayershell.keyboardFocus: mine ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None

      readonly property real ox: modelData.x
      readonly property real oy: modelData.y

      MouseArea {
        anchors.fill: parent
        enabled: clickPickerWin.mine
        onClicked: root.closeClickPicker()
      }

      Item {
        anchors.fill: parent
        focus: clickPickerWin.mine
        Keys.onPressed: function(event) {
          if (event.key === Qt.Key_Escape) {
            root.closeClickPicker()
            event.accepted = true
          }
        }
      }

      Rectangle {
        id: clickOutline
        property var retainedRect: ({ x: 0, y: 0, width: 0, height: 0 })
        property string retainedZone: ""
        Connections {
          target: root
          function onClickPickerPreviewRectChanged() {
            if (root.clickPickerPreviewRect) {
              clickOutline.retainedRect = root.clickPickerPreviewRect
              clickOutline.retainedZone = root.clickPickerHoverZone
            }
          }
        }
        opacity: clickPickerWin.mine && root.clickPickerPreviewRect !== null ? 1 : 0
        visible: opacity > 0.001
        Behavior on opacity { NumberAnimation { duration: Style.duration(140); easing.type: Easing.OutCubic } }
        x: retainedRect.x - clickPickerWin.ox + 6
        y: retainedRect.y - clickPickerWin.oy + 6
        width: Math.max(0, retainedRect.width - 12)
        height: Math.max(0, retainedRect.height - 12)
        radius: Style.cornerRadius
        color: Util.alpha(Commons.Color.accent, 0.20)
        border.color: Commons.Color.accent
        border.width: 2
        Behavior on x { NumberAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic } }
        Behavior on y { NumberAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic } }
        Behavior on width { NumberAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic } }
        Behavior on height { NumberAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic } }

        Rectangle {
          anchors.centerIn: parent
          width: clickLabel.implicitWidth + Style.space(36)
          height: clickLabel.implicitHeight + Style.space(20)
          radius: Style.cornerRadius
          color: Util.alpha(Commons.Color.background, 0.92)
          border.color: Commons.Color.accent
          border.width: 2
          Text {
            id: clickLabel
            anchors.centerIn: parent
            textFormat: Text.PlainText
            text: root.zoneLabel(clickOutline.retainedZone)
            color: Commons.Color.foreground
            font.family: Style.font.family
            font.pixelSize: Style.font.title
            font.weight: Font.DemiBold
          }
        }
      }

      Rectangle {
        id: clickCard
        visible: opacity > 0.001
        readonly property var box: root.clickPickerBox()
        readonly property int headerH: Style.space(28)
        x: box ? box.x - clickPickerWin.ox : 0
        y: box ? box.y - clickPickerWin.oy : 0
        width: box ? box.width : 0
        height: box ? box.height + headerH : 0
        radius: Style.cornerRadius
        color: Util.alpha(Commons.Color.popups.background, 0.97)
        border.color: Commons.Color.popups.border
        border.width: 1
        opacity: clickPickerWin.mine ? 1 : 0
        scale: clickPickerWin.mine ? 1 : 0.96
        Behavior on opacity { NumberAnimation { duration: Style.duration(160); easing.type: Easing.OutCubic } }
        Behavior on scale { NumberAnimation { duration: Style.duration(160); easing.type: Easing.OutCubic } }

        MouseArea {
          anchors.fill: parent
        }

        Text {
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.top: parent.top
          anchors.topMargin: Style.space(8)
          horizontalAlignment: Text.AlignHCenter
          textFormat: Text.PlainText
          text: strings.t("picker_hint")
          color: Commons.Color.popups.text
          font.family: Style.font.family
          font.pixelSize: Style.font.bodySmall
          font.weight: Font.Medium
        }

        Repeater {
          model: root.clickPickerCells
          Rectangle {
            id: pickerCell
            required property var modelData
            readonly property bool hot: root.clickPickerHoverZone === modelData.zone && root.clickPickerHoverLayout === modelData.layout
            readonly property bool sameLayout: root.clickPickerHoverLayout === modelData.layout
            x: clickCard.box ? modelData.x - clickCard.box.x : 0
            y: clickCard.box ? (modelData.y - clickCard.box.y) + clickCard.headerH : 0
            width: modelData.width
            height: modelData.height
            radius: Math.max(4, Style.cornerRadius - 4)
            color: hot ? Util.alpha(Commons.Color.accent, 0.80)
              : sameLayout ? Util.alpha(Commons.Color.popups.text, 0.16)
              : Util.alpha(Commons.Color.popups.text, 0.09)
            border.color: hot ? Commons.Color.accent : Util.alpha(Commons.Color.popups.text, 0.24)
            border.width: hot ? 2 : 1
            Behavior on color { ColorAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic } }

            MouseArea {
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onEntered: {
                root.clickPickerHoverZone = pickerCell.modelData.zone
                root.clickPickerHoverLayout = pickerCell.modelData.layout
                root.clickPickerPreviewRect = Snap.snapRect(root.clickPickerArea, pickerCell.modelData.zone)
              }
              onExited: {
                if (root.clickPickerHoverZone === pickerCell.modelData.zone && root.clickPickerHoverLayout === pickerCell.modelData.layout) {
                  root.clickPickerHoverZone = ""
                  root.clickPickerHoverLayout = -1
                  root.clickPickerPreviewRect = null
                }
              }
              onClicked: root.chooseClickPickerZone(pickerCell.modelData.zone, pickerCell.modelData.layout)
            }
          }
        }
      }
    }
  }

  // ----------------------------------------------------- snap assist overlay
  PanelWindow {
    id: assistWindow
    readonly property bool live: root.assist !== null
    screen: {
      var name = root.assistView ? root.assistView.screenName : ""
      if (!name) return Quickshell.screens.length ? Quickshell.screens[0] : null
      for (var i = 0; i < Quickshell.screens.length; i++) {
        if (String(Quickshell.screens[i].name) === name) return Quickshell.screens[i]
      }
      return Quickshell.screens.length ? Quickshell.screens[0] : null
    }
    visible: root.assistView !== null
    anchors { top: true; bottom: true; left: true; right: true }
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.namespace: "floating-controls-assist"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: live ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None

    readonly property real ox: screen ? screen.x : 0
    readonly property real oy: screen ? screen.y : 0

    MouseArea {
      anchors.fill: parent
      enabled: assistWindow.live
      hoverEnabled: true
      onPositionChanged: function(mouse) { root.assistPointer(mouse.x + assistWindow.ox, mouse.y + assistWindow.oy) }
      onClicked: root.closeAssist("clicked away")
    }

    Item {
      anchors.fill: parent
      focus: assistWindow.live
      Keys.onPressed: function(event) {
        if (event.key === Qt.Key_Escape) {
          root.closeAssist("escape")
          event.accepted = true
        }
      }
    }

    Item {
      id: assistFader
      anchors.fill: parent
      opacity: assistWindow.live ? 1 : 0
      Behavior on opacity { NumberAnimation { duration: Style.duration(assistWindow.live ? 180 : 120); easing.type: Easing.OutCubic } }
      onOpacityChanged: if (opacity === 0 && root.assist === null) { assistModel.clear(); root.assistView = null }

      Repeater {
        model: root.assistAllZones
        Rectangle {
          required property var modelData
          readonly property bool open: {
            var z = root.assistView ? root.assistView.zones : []
            for (var i = 0; i < z.length; i++) if (z[i].zone === modelData.zone) return true
            return false
          }
          readonly property bool current: open && root.assistView.zones[0].zone === modelData.zone
          x: modelData.rect.x - assistWindow.ox + 6
          y: modelData.rect.y - assistWindow.oy + 6
          width: Math.max(0, modelData.rect.width - 12)
          height: Math.max(0, modelData.rect.height - 12)
          radius: Style.cornerRadius
          color: Util.alpha(Commons.Color.background, current ? 0.94 : 0.78)
          border.color: current ? Commons.Color.accent : Util.alpha(Commons.Color.foreground, 0.16)
          border.width: 2
          opacity: open ? 1 : 0
          Behavior on opacity { NumberAnimation { duration: Style.duration(160); easing.type: Easing.OutCubic } }
          Behavior on color { ColorAnimation { duration: Style.duration(160); easing.type: Easing.OutCubic } }
          Behavior on border.color { ColorAnimation { duration: Style.duration(160); easing.type: Easing.OutCubic } }
        }
      }

      Item {
        id: tileLayer
        anchors.fill: parent

        SequentialAnimation {
          id: tileSwap
          NumberAnimation { target: tileLayer; property: "opacity"; to: 0; duration: Style.duration(80); easing.type: Easing.OutCubic }
          ScriptAction { script: root.assistApplyTiles() }
          NumberAnimation { target: tileLayer; property: "opacity"; to: 1; duration: Style.duration(140); easing.type: Easing.OutCubic }
        }

        Repeater {
          model: assistModel
          Rectangle {
            id: tile
            required property string address
            required property string title
            required property string appClass
            required property real aspect
            required property int index
            readonly property var box: root.assistTiles[index] || ({ x: 0, y: 0, width: 0, height: 0 })
            readonly property bool hot: root.assistHover === address
            x: box.x - assistWindow.ox
            y: box.y - assistWindow.oy
            width: box.width
            height: box.height
            radius: Style.cornerRadius
            color: hot ? Qt.tint(Commons.Color.popups.background, Util.alpha(Commons.Color.accent, 0.16)) : Commons.Color.popups.background
            border.color: hot ? Commons.Color.accent : Util.alpha(Commons.Color.popups.text, 0.18)
            border.width: hot ? 2 : 1
            Behavior on color { ColorAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic } }
            Behavior on border.color { ColorAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic } }

            Image {
              id: appIcon
              anchors.left: parent.left
              anchors.leftMargin: root.assistInner
              y: Math.round((root.assistHeader - height) / 2)
              width: Style.space(20)
              height: width
              sourceSize.width: width
              sourceSize.height: height
              source: root.iconFor(tile.appClass)
              asynchronous: true
            }

            Text {
              anchors.left: appIcon.right
              anchors.leftMargin: Style.space(8)
              anchors.right: parent.right
              anchors.rightMargin: root.assistInner
              anchors.verticalCenter: appIcon.verticalCenter
              text: tile.title
              textFormat: Text.PlainText
              elide: Text.ElideRight
              maximumLineCount: 1
              color: Commons.Color.popups.text
              font.family: Style.font.family
              font.pixelSize: Style.font.body
            }

            Item {
              id: shotArea
              x: root.assistInner
              y: root.assistHeader
              width: Math.max(0, tile.width - root.assistInner * 2)
              height: Math.max(0, tile.height - root.assistHeader - root.assistInner)
              clip: true
              Rectangle {
                anchors.fill: parent
                color: Util.alpha(Commons.Color.popups.text, 0.05)
              }
              ScreencopyView {
                id: shot
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.top: parent.top
                captureSource: root.toplevelFor(tile.address)
                paintCursor: false
                constraintSize: Qt.size(shotArea.width, shotArea.height)
                opacity: hasContent ? 1 : 0
                Behavior on opacity { NumberAnimation { duration: Style.duration(140); easing.type: Easing.OutCubic } }
              }
              Image {
                anchors.centerIn: parent
                visible: !shot.hasContent
                width: Math.round(Math.min(shotArea.width, shotArea.height) * 0.4)
                height: width
                sourceSize.width: width
                sourceSize.height: height
                source: appIcon.source
                asynchronous: true
              }
            }

            MouseArea {
              anchors.fill: parent
              enabled: root.assist !== null && tileLayer.opacity > 0.5
              hoverEnabled: true
              acceptedButtons: Qt.LeftButton
              cursorShape: Qt.PointingHandCursor
              onEntered: { assistDwell.stop(); root.assistHover = tile.address }
              onExited: if (root.assistHover === tile.address) root.assistHover = ""
              onClicked: root.pickAssist(tile.address)
            }
          }
        }
      }
    }
  }
}
