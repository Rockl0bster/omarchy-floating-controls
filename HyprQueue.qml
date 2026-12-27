// Bounded hyprctl query pool and command dispatcher.
// Adapted from BassSnap's HyprQueue.qml (https://github.com/iamMrBass/BassSnap, MIT License).
import QtQuick
import Quickshell.Io

Item {
  id: hq

  property string bin: "hyprctl"
  property int maxQueries: 4
  property int queryDeadlineMs: 1200
  property int maxQueued: 8
  property int commandDeadlineMs: 2500
  property int commandTtlMs: 3000

  property int created: 0
  property int queries: 0
  property int refused: 0
  property int timedOut: 0
  property int batches: 0
  property int dropped: 0
  signal note(string message)

  function stats() {
    return {
      processes: created,
      idle: idle.length,
      queued: queue.length,
      queries: queries,
      refused: refused,
      timedOut: timedOut,
      batches: batches,
      dropped: dropped
    }
  }

  property var idle: []

  function query(cmd, onDone) {
    var p = idle.pop()
    if (!p) {
      if (created >= maxQueries) {
        refused += 1
        note("query " + cmd + " refused: " + maxQueries + " already running")
        if (onDone) Qt.callLater(onDone, null)
        return
      }
      created += 1
      p = queryComponent.createObject(hq)
    }
    queries += 1
    p.start(cmd, onDone)
  }

  Component {
    id: queryComponent
    Process {
      id: q
      property var onDone: null
      property string cmd: ""
      property bool abandoned: false

      function start(c, cb) {
        cmd = Array.isArray(c) ? c.join(" ") : String(c)
        onDone = cb
        abandoned = false
        command = Array.isArray(c) ? [hq.bin, "-j"].concat(c) : [hq.bin, "-j", c]
        deadline.restart()
        running = true
      }

      function finish(value) {
        var cb = onDone
        onDone = null
        deadline.stop()
        if (cb) cb(value)
      }

      stdout: StdioCollector { id: col; waitForEnd: true }

      onExited: {
        var parsed = null
        if (!abandoned) {
          try { parsed = JSON.parse(col.text || "null") } catch (e) { parsed = null }
        }
        hq.idle.push(q)
        finish(parsed)
      }

      property Timer deadline: Timer {
        interval: hq.queryDeadlineMs
        onTriggered: {
          q.abandoned = true
          hq.timedOut += 1
          hq.note("query " + q.cmd + " timed out after " + hq.queryDeadlineMs + " ms, killed")
          q.finish(null)
          q.running = false
          q.reap.restart()
        }
      }

      property Timer reap: Timer {
        interval: 1000
        onTriggered: if (q.running) q.signal(9)
      }
    }
  }

  property var queue: []

  function dispatch(lua, opts) {
    var o = opts || {}
    var item = { lua: lua, key: o.key || "", at: Date.now(), onDropped: o.onDropped || null }
    if (item.key) {
      for (var i = 0; i < queue.length; i++) {
        if (queue[i].key === item.key) {
          drop(queue.splice(i, 1)[0], "superseded")
          break
        }
      }
    }
    while (queue.length >= maxQueued) drop(queue.shift(), "queue full")
    queue.push(item)
    pump()
  }

  function drop(item, why) {
    dropped += 1
    note("window command dropped: " + why)
    if (item.onDropped) Qt.callLater(item.onDropped, why)
  }

  property bool busy: false

  function pump() {
    if (busy) return
    while (queue.length) {
      var item = queue.shift()
      if (Date.now() - item.at > commandTtlMs) { drop(item, "stale"); continue }
      busy = true
      runner.current = item
      runner.killed = false
      runner.command = [bin, "--batch", item.lua]
      batches += 1
      runnerDeadline.restart()
      runner.running = true
      return
    }
  }

  function finishRun() {
    if (!busy) return
    runnerDeadline.stop()
    runnerReap.stop()
    var item = runner.current
    runner.current = null
    busy = false
    if (runner.killed && item) drop(item, "timed out")
    pump()
  }

  Process {
    id: runner
    property var current: null
    property bool killed: false
    stdout: StdioCollector { waitForEnd: true }
    onExited: hq.finishRun()
  }

  Timer {
    id: runnerDeadline
    interval: hq.commandDeadlineMs
    onTriggered: {
      runner.killed = true
      runner.running = false
      runnerReap.restart()
    }
  }

  Timer {
    id: runnerReap
    interval: 1000
    onTriggered: {
      if (runner.running) runner.signal(9)
      else hq.finishRun()
    }
  }
}
