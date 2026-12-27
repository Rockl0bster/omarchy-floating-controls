// Pure geometry, layout math, and event parsing for Floating Controls.
// No Qt, no I/O — unit-testable with plain Node/Python and importable from QML.
// Snap zone, layout picker, and Snap Assist geometry adapted from BassSnap
// (https://github.com/iamMrBass/BassSnap, MIT License), extended with rotated
// monitor support and floating-workspace filtering.
.pragma library

var FLOATING_WORKSPACE_TAG = "omarchy-floating-workspace"

// Logical monitor bounds accounting for scale and 90/270-degree rotation.
function monitorRect(mon) {
  if (!mon) return null
  var scale = Number(mon.scale) > 0 ? Number(mon.scale) : 1
  var rawW = Number(mon.width) || 0
  var rawH = Number(mon.height) || 0
  var transform = Number(mon.transform) || 0
  if (transform === 1 || transform === 3 || transform === 5 || transform === 7) {
    var tmp = rawW
    rawW = rawH
    rawH = tmp
  }
  var w = Math.round(rawW / scale)
  var h = Math.round(rawH / scale)
  if (!(w > 0 && h > 0)) return null
  return { x: Number(mon.x) || 0, y: Number(mon.y) || 0, width: w, height: h }
}

// Usable monitor work area in logical pixels after subtracting reserved areas.
function workArea(mon) {
  var m = monitorRect(mon)
  if (!m) return null
  var r = Array.isArray(mon.reserved) ? mon.reserved : [0, 0, 0, 0]
  var left = Number(r[0]) || 0
  var top = Number(r[1]) || 0
  var right = Number(r[2]) || 0
  var bottom = Number(r[3]) || 0
  var w = m.width - left - right
  var h = m.height - top - bottom
  if (!(w > 0 && h > 0)) return null
  return { x: m.x + left, y: m.y + top, width: w, height: h }
}

function inRect(r, x, y) {
  return !!r && x >= r.x && x < r.x + r.width && y >= r.y && y < r.y + r.height
}

function monitorAt(monitors, x, y) {
  if (!Array.isArray(monitors) || !monitors.length) return null
  for (var i = 0; i < monitors.length; i++) {
    var r = monitorRect(monitors[i])
    if (r && inRect(r, x, y)) return monitors[i]
  }
  return monitors[0]
}

function isFloatingWorkspaceWindow(client) {
  if (!client || !client.floating) return false
  var tags = client.tags
  if (!Array.isArray(tags)) return false
  for (var i = 0; i < tags.length; i++) {
    if (String(tags[i]).replace(/\*$/, "") === FLOATING_WORKSPACE_TAG) return true
  }
  return false
}

// Every pixel assigned cleanly, even for odd work-area dimensions.
function snapRect(a, zone) {
  if (!a) return null
  var lw = Math.floor(a.width / 2), rw = a.width - lw
  var th = Math.floor(a.height / 2), bh = a.height - th
  var rx = a.x + lw, by = a.y + th
  var t1 = Math.floor(a.width / 3), t2 = Math.floor(a.width / 3), t3 = a.width - t1 - t2
  switch (zone) {
    case "left": return { x: a.x, y: a.y, width: lw, height: a.height }
    case "right": return { x: rx, y: a.y, width: rw, height: a.height }
    case "top": return { x: a.x, y: a.y, width: a.width, height: th }
    case "bottom": return { x: a.x, y: by, width: a.width, height: bh }
    case "top-left": return { x: a.x, y: a.y, width: lw, height: th }
    case "top-right": return { x: rx, y: a.y, width: rw, height: th }
    case "bottom-left": return { x: a.x, y: by, width: lw, height: bh }
    case "bottom-right": return { x: rx, y: by, width: rw, height: bh }
    case "left-third": return { x: a.x, y: a.y, width: t1, height: a.height }
    case "center-third": return { x: a.x + t1, y: a.y, width: t2, height: a.height }
    case "right-third": return { x: a.x + t1 + t2, y: a.y, width: t3, height: a.height }
    case "left-two-thirds": return { x: a.x, y: a.y, width: t1 + t2, height: a.height }
    case "right-two-thirds": return { x: a.x + t1, y: a.y, width: t2 + t3, height: a.height }
    case "maximize": return { x: a.x, y: a.y, width: a.width, height: a.height }
  }
  return null
}

function zoneFromCursor(a, cx, cy, threshold) {
  if (!a) return null
  var t = Number(threshold) > 0 ? Number(threshold) : 32
  var nl = cx <= a.x + t
  var nr = cx >= a.x + a.width - t
  var nt = cy <= a.y + t
  var nb = cy >= a.y + a.height - t
  if (nt && nl) return "top-left"
  if (nt && nr) return "top-right"
  if (nb && nl) return "bottom-left"
  if (nb && nr) return "bottom-right"
  if (nt) return "top"
  if (nl) return "left"
  if (nr) return "right"
  return null
}

var LAYOUTS = [
  ["left", "right"],
  ["left-two-thirds", "right-third"],
  ["left-third", "right-two-thirds"],
  ["left-third", "center-third", "right-third"],
  ["top-left", "top-right", "bottom-left", "bottom-right"],
  ["maximize"]
]

function pickerCells(box) {
  if (!box) return []
  var pad = Math.max(10, Math.round(box.height * 0.10))
  var gap = Math.max(8, Math.round(box.width * 0.016))
  var n = LAYOUTS.length
  var thumbW = Math.floor((box.width - pad * 2 - gap * (n - 1)) / n)
  var thumbH = box.height - pad * 2
  var inset = Math.max(2, Math.round(thumbH * 0.03))
  var cells = []
  for (var i = 0; i < n; i++) {
    var tx = box.x + pad + i * (thumbW + gap)
    var ty = box.y + pad
    var mini = { x: tx, y: ty, width: thumbW, height: thumbH }
    var zones = LAYOUTS[i]
    for (var j = 0; j < zones.length; j++) {
      var r = snapRect(mini, zones[j])
      if (!r) continue
      cells.push({
        zone: zones[j],
        layout: i,
        x: r.x + inset,
        y: r.y + inset,
        width: Math.max(1, r.width - inset * 2),
        height: Math.max(1, r.height - inset * 2)
      })
    }
  }
  return cells
}

function pickerCellAt(cells, cx, cy) {
  for (var i = 0; i < (cells || []).length; i++) {
    var c = cells[i]
    if (cx >= c.x && cx < c.x + c.width && cy >= c.y && cy < c.y + c.height) return c
  }
  return null
}

// Shrink a zone rect by decoration extents [left, top, right, bottom] so the
// client surface plus its titlebar and border fit exactly inside the zone.
function insetRect(r, e) {
  var ext = Array.isArray(e) ? e : [0, 0, 0, 0]
  var l = Math.max(0, Number(ext[0]) || 0)
  var t = Math.max(0, Number(ext[1]) || 0)
  var rr = Math.max(0, Number(ext[2]) || 0)
  var b = Math.max(0, Number(ext[3]) || 0)
  return {
    x: r.x + l,
    y: r.y + t,
    width: Math.max(1, r.width - l - rr),
    height: Math.max(1, r.height - t - b)
  }
}

function outerRect(client, ext) {
  var e = Array.isArray(ext) ? ext : [0, 0, 0, 0]
  var l = Math.max(0, Number(e[0]) || 0)
  var t = Math.max(0, Number(e[1]) || 0)
  var rr = Math.max(0, Number(e[2]) || 0)
  var b = Math.max(0, Number(e[3]) || 0)
  return {
    x: client.at[0] - l,
    y: client.at[1] - t,
    width: client.size[0] + l + rr,
    height: client.size[1] + t + b
  }
}

function parseEvent(line) {
  var s = String(line || "")
  var i = s.indexOf(">>")
  if (i <= 0) return null
  return { name: s.slice(0, i), data: s.slice(i + 2) }
}

function parseDrag(data) {
  var s = String(data || "")
  var prefix = "floating-controls,"
  if (s.indexOf(prefix) !== 0) return null
  var rest = s.slice(prefix.length)
  if (rest === "drag-end") return { phase: "end", address: "" }
  if (rest === "drag-start") return { phase: "start", address: "" }
  if (rest.indexOf("drag-start,") === 0) {
    var addr = rest.slice("drag-start,".length)
    return /^0x[0-9a-fA-F]+$/.test(addr) ? { phase: "start", address: addr } : null
  }
  return null
}

function layoutFor(zone, layoutIndex) {
  if (layoutIndex >= 0 && layoutIndex < LAYOUTS.length) {
    var chosen = LAYOUTS[layoutIndex]
    if (chosen.indexOf(zone) >= 0) return chosen.length > 1 ? chosen : null
  }
  for (var i = 0; i < LAYOUTS.length; i++) {
    if (LAYOUTS[i].indexOf(zone) >= 0) return LAYOUTS[i].length > 1 ? LAYOUTS[i] : null
  }
  return null
}

function overlapArea(a, b) {
  var x = Math.max(0, Math.min(a.x + a.width, b.x + b.width) - Math.max(a.x, b.x))
  var y = Math.max(0, Math.min(a.y + a.height, b.y + b.height) - Math.max(a.y, b.y))
  return x * y
}

function placedZone(area, rect, tol) {
  var t = tol === undefined ? 12 : tol
  var zones = [
    "left", "right", "top-left", "top-right", "bottom-left", "bottom-right",
    "left-third", "center-third", "right-third", "left-two-thirds", "right-two-thirds"
  ]
  for (var i = 0; i < zones.length; i++) {
    var z = snapRect(area, zones[i])
    if (Math.abs(rect.x - z.x) <= t && Math.abs(rect.y - z.y) <= t &&
        Math.abs(rect.width - z.width) <= t && Math.abs(rect.height - z.height) <= t) {
      return zones[i]
    }
  }
  return null
}

function assistPlan(area, zone, layoutIndex, snapped, clients, wsName, deco, fallback) {
  var layout = layoutFor(zone, layoutIndex)
  if (!area || !layout) return null
  var fb = Array.isArray(fallback) ? fallback : [0, 0, 0, 0]
  var wins = []
  var normSnapped = String(snapped || "").toLowerCase()
  for (var i = 0; i < (clients || []).length; i++) {
    var c = clients[i]
    if (!c || !c.address || String(c.address).toLowerCase() === normSnapped) continue
    if (!isFloatingWorkspaceWindow(c)) continue
    if (c.mapped === false || c.hidden || c.pinned || c.fullscreen) continue
    if (!c.workspace || String(c.workspace.name) !== String(wsName)) continue
    if (!Array.isArray(c.at) || !Array.isArray(c.size) || !(c.size[0] > 1 && c.size[1] > 1)) continue
    if (!c.title && !c.class) continue
    var ext = (deco && (deco[c.address] || deco[String(c.address).toLowerCase()])) || fb
    var o = outerRect(c, ext)
    wins.push({ client: c, outer: o, placed: placedZone(area, o, 14) !== null })
  }
  var holding = {}
  var zones = []
  for (var z = 0; z < layout.length; z++) {
    if (layout[z] === zone) continue
    var rect = snapRect(area, layout[z])
    var size = rect.width * rect.height
    var covered = 0, holders = []
    for (var w = 0; w < wins.length; w++) {
      if (!wins[w].placed) continue
      var part = overlapArea(wins[w].outer, rect) / size
      if (part >= 0.25) {
        covered += part
        holders.push(wins[w].client.address)
      }
    }
    if (covered >= 0.5) {
      for (var h = 0; h < holders.length; h++) holding[holders[h]] = true
    } else {
      zones.push({ zone: layout[z], rect: rect })
    }
  }
  var candidates = []
  for (var k = 0; k < wins.length; k++) {
    var x = wins[k].client
    if (holding[x.address]) continue
    candidates.push({
      address: String(x.address),
      title: String(x.title || x.class || ""),
      class: String(x.class || ""),
      at: x.at,
      size: x.size,
      floating: !!x.floating,
      order: Number(x.focusHistoryID) || 0
    })
  }
  candidates.sort(function(a, b) { return a.order - b.order })
  if (!zones.length || !candidates.length) return null
  return { zones: zones, candidates: candidates }
}

function zoneAt(zones, x, y) {
  for (var i = 0; i < (zones || []).length; i++) {
    if (inRect(zones[i].rect, x, y)) return zones[i].zone
  }
  return null
}

function assistFlow(rect, aspects, opts) {
  var o = opts || {}
  var pad = o.pad === undefined ? 32 : o.pad
  var gap = o.gap === undefined ? 20 : o.gap
  var header = o.header === undefined ? 34 : o.header
  var inner = o.inner === undefined ? 10 : o.inner
  var maxPreview = o.maxPreview === undefined ? 480 : o.maxPreview
  var lo = o.minAspect === undefined ? 0.7 : o.minAspect
  var hi = o.maxAspect === undefined ? 2.2 : o.maxAspect
  var n = (aspects || []).length
  if (!n) return []
  var W = Math.max(80, rect.width - pad * 2)
  var H = Math.max(80, rect.height - pad * 2)
  var a = []
  for (var i = 0; i < n; i++) {
    var v = Number(aspects[i])
    a.push(Math.min(hi, Math.max(lo, v > 0 ? v : 1.6)))
  }
  function widths(ph) {
    return a.map(function(x) { return Math.round(x * ph) + inner * 2 })
  }
  function wrap(ws, limit) {
    var rows = [[]], used = 0
    for (var i = 0; i < ws.length; i++) {
      if (ws[i] > limit) return null
      var need = (rows[rows.length - 1].length ? gap : 0) + ws[i]
      if (used + need > limit && rows[rows.length - 1].length) {
        rows.push([])
        used = 0
        need = ws[i]
      }
      rows[rows.length - 1].push(i)
      used += need
    }
    return rows
  }
  function fits(ph) {
    var rows = wrap(widths(ph), W)
    if (!rows) return null
    var th = header + ph + inner
    return rows.length * th + gap * (rows.length - 1) <= H ? rows : null
  }
  var best = 0
  for (var a0 = 24, b0 = Math.max(24, Math.floor(maxPreview)); a0 <= b0;) {
    var mid = Math.floor((a0 + b0) / 2)
    if (fits(mid)) { best = mid; a0 = mid + 1 } else b0 = mid - 1
  }
  if (!best) best = 24
  var ws = widths(best)
  var rows = wrap(ws, W) || [ws.map(function(_, i) { return i })]
  var count = rows.length
  for (var l = 0, r = W; l <= r;) {
    var m = Math.floor((l + r) / 2)
    var t = wrap(ws, m)
    if (t && t.length <= count) { rows = t; r = m - 1 } else l = m + 1
  }
  var th = header + best + inner
  var totalH = rows.length * th + gap * (rows.length - 1)
  var y = rect.y + Math.round((rect.height - totalH) / 2)
  var tiles = []
  for (var ri = 0; ri < rows.length; ri++) {
    var row = rows[ri]
    var rowW = gap * (row.length - 1)
    for (var j = 0; j < row.length; j++) rowW += ws[row[j]]
    var x = rect.x + Math.round((rect.width - rowW) / 2)
    for (var j2 = 0; j2 < row.length; j2++) {
      var idx = row[j2]
      tiles[idx] = { x: x, y: y, width: ws[idx], height: th }
      x += ws[idx] + gap
    }
    y += th + gap
  }
  return tiles
}
