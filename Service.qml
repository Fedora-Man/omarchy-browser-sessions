import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import "Model.js" as Model

// Browser sessions service.
//
// The shell creates exactly one instance (manifest "service" entry point);
// every bar copy of the widget (one per monitor) binds to it.
//
// Live windows come from Hyprland (so they are instant and carry the Wayland
// toplevel used for previews). Tab counts and saved sessions come from
// bin/browser-sessions, which reads each browser's on-disk session file.
Item {
  id: root

  readonly property string pluginId: "fedoraman.browser-sessions"

  // Injected by the shell.
  property var shell: null

  // Pushed in by the bar widget from its shell.json entry.
  property var settings: ({})

  readonly property bool autosaveEnabled: boolSetting("autosaveEnabled", false)
  readonly property int autosaveMinutes: intSetting("autosaveMinutes", 30, 5, 1440)
  readonly property int autosaveKeep: intSetting("autosaveKeep", 10, 1, 100)
  readonly property int confirmTabThreshold: intSetting("confirmTabThreshold", 30, 1, 1000)

  readonly property string helper: decodeURIComponent(String(Qt.resolvedUrl("bin/browser-sessions")).replace(/^file:\/\//, ""))

  // ----- data from the helper -----
  property var liveBrowsers: []     // [{key, name, profile, profileLabel, tabCount, windows:[...]}]
  property var sessions: []         // summaries, newest first
  property var helperErrors: []
  property bool loaded: false
  property bool refreshing: stateProcess.running
  property string busyAction: ""    // "save" | "restore" | "delete" | "rename" | ""
  property string message: ""
  property bool messageIsError: false
  property double nowMs: Date.now()

  // disk window by normalized Hyprland address
  readonly property var diskByAddress: {
    var map = ({})
    for (var i = 0; i < liveBrowsers.length; i++) {
      var ws = liveBrowsers[i].windows || []
      for (var j = 0; j < ws.length; j++)
        if (ws[j].address) map[Model.normAddress(ws[j].address)] = ws[j]
    }
    return map
  }

  readonly property int liveTabCount: {
    var n = 0
    for (var i = 0; i < liveBrowsers.length; i++) n += liveBrowsers[i].tabCount || 0
    return n
  }

  // Every open browser / web-app window, from Hyprland.
  readonly property var windows: {
    var tops = Hyprland.toplevels.values
    var out = []
    for (var i = 0; i < tops.length; i++) {
      var t = tops[i]
      if (!t) continue
      var cls = t.wayland ? String(t.wayland.appId || "") : ""
      if (!cls && t.lastIpcObject) cls = String(t.lastIpcObject["class"] || "")
      var b = Model.browserForClass(cls)
      var web = !b && Model.isWebApp(cls)
      if (!b && !web) continue
      var disk = diskByAddress[Model.normAddress(t.address)]
      out.push({
        toplevel: t,
        key: b ? b.key : "webapp",
        browserName: b ? b.name : "Web apps",
        glyph: b ? b.glyph : "󰖟",
        webApp: web,
        site: web ? Model.webAppSite(cls) : "",
        title: web ? String(t.title || "") : Model.stripBrowserSuffix(t.title),
        workspace: t.workspace ? String(t.workspace.name) : "",
        address: String(t.address || ""),
        tabCount: disk ? disk.tabCount : -1
      })
    }
    out.sort(function(a, b) {
      if (a.webApp !== b.webApp) return a.webApp ? 1 : -1
      if (a.browserName !== b.browserName) return a.browserName < b.browserName ? -1 : 1
      return (parseInt(a.workspace) || 0) - (parseInt(b.workspace) || 0)
    })
    return out
  }

  readonly property int browserWindowCount: {
    var n = 0
    for (var i = 0; i < windows.length; i++) if (!windows[i].webApp) n++
    return n
  }

  readonly property var lastAutosave: {
    for (var i = 0; i < sessions.length; i++) if (sessions[i].auto) return sessions[i]
    return null
  }

  // ----- settings helpers -----
  function setting(name, fallback) {
    var v = settings ? settings[name] : undefined
    return v === undefined || v === null ? fallback : v
  }
  function boolSetting(name, fallback) {
    var v = setting(name, fallback)
    return v === true || v === "true" || v === 1
  }
  function intSetting(name, fallback, min, max) {
    var n = parseInt(String(setting(name, fallback)), 10)
    if (!isFinite(n)) n = fallback
    return Math.max(min, Math.min(max, n))
  }

  // ----- public API -----
  function refresh() {
    nowMs = Date.now()
    if (!stateProcess.running) stateProcess.running = true
  }

  function focusWindow(address) {
    var a = Model.normAddress(address)
    if (!/^[0-9a-f]+$/.test(a)) return
    Hyprland.dispatch('hl.dsp.focus({window = hl.get_window("address:0x' + a + '")})')
  }

  function saveNow(name) {
    var args = ["save"]
    if (name && String(name).trim() !== "") args.push("--name", String(name).trim())
    runAction("save", args)
  }

  function autosave() {
    runAction("autosave", ["save", "--auto", "--keep", String(autosaveKeep)])
  }

  function restoreSession(id, windowIndex) {
    var args = ["restore", String(id)]
    if (windowIndex !== undefined && windowIndex !== null && windowIndex >= 0) args.push("--window", String(windowIndex))
    runAction("restore", args)
  }

  function deleteSession(id) { runAction("delete", ["delete", String(id)]) }
  function renameSession(id, name) {
    var n = String(name || "").trim()
    if (n === "") return
    runAction("rename", ["rename", String(id), n])
  }

  function sessionById(id) {
    for (var i = 0; i < sessions.length; i++) if (sessions[i].id === id) return sessions[i]
    return null
  }

  // ----- action queue -----
  property var _queue: []
  property string _currentAction: ""

  function runAction(kind, args) {
    var q = _queue.slice()
    q.push({ kind: kind, args: args })
    _queue = q
    _pump()
  }

  function _pump() {
    if (actionProcess.running || _queue.length === 0) return
    var next = _queue[0]
    _queue = _queue.slice(1)
    _currentAction = next.kind
    if (next.kind !== "autosave") busyAction = next.kind
    actionProcess.command = ["python3", helper].concat(next.args)
    actionProcess.running = true
  }

  function setMessage(text, isError) {
    message = text
    messageIsError = !!isError
    messageTimer.restart()
  }

  function handleActionResult(kind, exitCode, out, err) {
    busyAction = ""
    var data = null
    try { data = JSON.parse(out) } catch (e) { data = null }
    if (exitCode !== 0 || !data) {
      if (kind !== "autosave") setMessage(String(err || "").trim().split("\n").pop() || (kind + " failed"), true)
      else console.warn("[browser-sessions] autosave failed: " + err)
    } else if (kind === "save") {
      setMessage(data.saved ? "Saved “" + data.name + "”" : data.reason, !data.saved)
    } else if (kind === "restore") {
      var parts = [Model.plural(data.windowsOpened, "window") + " opened"]
      if (data.tabsSkipped > 0) parts.push(data.tabsSkipped + " internal pages skipped")
      if (data.errors && data.errors.length) parts.push(data.errors.join("; "))
      setMessage(parts.join(" · "), data.errors && data.errors.length > 0)
    } else if (kind === "delete") {
      setMessage("Session deleted", false)
    } else if (kind === "rename") {
      setMessage("Renamed to “" + data.name + "”", false)
    }
    refresh()
    _pump()
  }

  // ----- processes -----
  Process {
    id: stateProcess
    command: ["python3", root.helper, "state"]
    stdout: StdioCollector { id: stateOut; waitForEnd: true }
    stderr: StdioCollector { id: stateErr; waitForEnd: true }
    onExited: function(exitCode) {
      if (exitCode !== 0) {
        console.warn("[browser-sessions] state failed: " + stateErr.text)
        root.helperErrors = [String(stateErr.text || "helper failed").trim().split("\n").pop()]
        return
      }
      try {
        var data = JSON.parse(stateOut.text)
        root.liveBrowsers = data.live.browsers || []
        root.helperErrors = data.live.errors || []
        root.sessions = data.sessions || []
        root.loaded = true
      } catch (e) {
        console.warn("[browser-sessions] bad state output: " + e)
      }
    }
  }

  Process {
    id: actionProcess
    stdout: StdioCollector { id: actionOut; waitForEnd: true }
    stderr: StdioCollector { id: actionErr; waitForEnd: true }
    onExited: function(exitCode) {
      root.handleActionResult(root._currentAction, exitCode, String(actionOut.text || ""), String(actionErr.text || ""))
    }
  }

  Timer {
    id: messageTimer
    interval: 6000
    onTriggered: root.message = ""
  }

  Timer {
    id: autosaveTimer
    interval: root.autosaveMinutes * 60000
    repeat: true
    running: root.autosaveEnabled
    onTriggered: root.autosave()
  }

  // Keeps relative times ("5 min ago") fresh.
  Timer {
    interval: 60000
    repeat: true
    running: true
    onTriggered: root.nowMs = Date.now()
  }

  IpcHandler {
    target: root.pluginId
    function open(): void { if (root.shell) root.shell.summon(root.pluginId, "") }
    function close(): void { if (root.shell) root.shell.hide(root.pluginId) }
    function show(): void { if (root.shell) root.shell.summon(root.pluginId, "") }
    function hide(): void { if (root.shell) root.shell.hide(root.pluginId) }
    function toggle(): void { if (root.shell) root.shell.toggle(root.pluginId, "") }
    function save(): string { root.saveNow(""); return "ok" }
    function refresh(): string { root.refresh(); return "ok" }
    function summary(): string {
      return JSON.stringify({ windows: root.browserWindowCount, tabs: root.liveTabCount, sessions: root.sessions.length })
    }
  }

  Component.onCompleted: refresh()
}
