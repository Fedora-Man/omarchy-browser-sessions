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
  // Tabs just closed that the browser's session file may still list:
  // [{address, urls, remaining, until}]. Hidden until the file catches up.
  property var _closedPending: []

  function applyClosedPending(browsers) {
    var now = Date.now()
    var keep = []
    for (var p = 0; p < _closedPending.length; p++) {
      var e = _closedPending[p]
      if (e.until < now) continue
      var addr = Model.normAddress(e.address)
      var stale = false
      for (var i = 0; i < browsers.length; i++) {
        var ws = browsers[i].windows || []
        for (var j = 0; j < ws.length; j++) {
          var w = ws[j]
          if (!w.address || Model.normAddress(w.address) !== addr) continue
          if (w.tabs.length <= e.remaining) continue   // the file has caught up
          stale = true
          for (var u = 0; u < e.urls.length; u++) {
            // Drop the last copy of each closed URL that is not on screen.
            for (var k = w.tabs.length - 1; k >= 0; k--) {
              if (w.tabs[k].url !== e.urls[u] || k === w.selected) continue
              w.tabs.splice(k, 1)
              if (w.selected > k) w.selected--
              browsers[i].tabCount = Math.max(0, (browsers[i].tabCount || 0) - (w.webApp ? 0 : 1))
              break
            }
          }
          w.tabCount = w.tabs.length
        }
      }
      if (stale) keep.push(e)
    }
    _closedPending = keep
    return browsers
  }

  function noteClosedTabs(windows) {
    var until = Date.now() + 60000
    var list = _closedPending.slice()
    for (var i = 0; i < (windows || []).length; i++)
      list.push({ address: windows[i].address, urls: windows[i].urls, remaining: windows[i].remaining, until: until })
    _closedPending = list
    liveBrowsers = applyClosedPending(JSON.parse(JSON.stringify(liveBrowsers)))
    if (_closedPending.length) pendingRefresh.restart()
  }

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
      var shown = disk && disk.tabs && disk.tabs.length ? disk.tabs[Math.min(disk.selected || 0, disk.tabs.length - 1)] : null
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
        tabCount: disk ? disk.tabCount : -1,
        activated: !!t.activated,
        // The page on screen, from the session file (a few seconds behind).
        url: shown ? String(shown.url || "") : ""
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

  // ----- closed windows -----
  // A browser window that closes stays in the view, grayed, as long as a saved
  // session holds it: [{address, key, browserName, glyph, webApp, site, title,
  // closedAt, sessionId, sessionName, savedAt, windowIndex, tabCount}].
  // Persisted in closed.json so it survives shell restarts.
  readonly property string dataDir: (Quickshell.env("XDG_DATA_HOME") || (Quickshell.env("HOME") + "/.local/share")) + "/omarchy-browser-sessions"
  readonly property int closedLimit: 24
  property var closedWindows: []
  property bool _closedLoaded: false
  property var _prevOpen: ({})
  // Windows being removed or moved on purpose: no grayed card when they close.
  property var _noClosedCard: ({})

  function skipClosedCard(address, skip) {
    var m = Object.assign({}, _noClosedCard)
    if (skip) m[Model.normAddress(address)] = true
    else delete m[Model.normAddress(address)]
    _noClosedCard = m
  }
  // Bumped whenever a window picture is written, so Image sources reload.
  property int thumbVersion: 0

  function thumbPath(address) {
    return dataDir + "/thumbs/" + Model.normAddress(address) + ".png"
  }

  function noteThumbSaved() { thumbVersion++ }

  // The newest saved session holding this window: by Hyprland address, or
  // by browser + title for sessions saved before addresses were recorded.
  function findSnapshot(win) {
    var addr = Model.normAddress(win.address)
    for (var pass = 0; pass < 2; pass++) {
      for (var i = 0; i < sessions.length; i++) {
        var ws = sessions[i].windows || []
        for (var j = 0; j < ws.length; j++) {
          var w = ws[j]
          var hit = pass === 0
              ? (w.address && Model.normAddress(w.address) === addr)
              : (!w.address && !!w.webApp === !!win.webApp
                 && (win.webApp || w.browserKey === win.key)
                 && w.title !== "" && String(win.title).indexOf(w.title) === 0)
          if (hit) return { session: sessions[i], window: w }
        }
      }
    }
    return null
  }

  function trackClosures() {
    var now = ({})
    for (var i = 0; i < windows.length; i++) now[Model.normAddress(windows[i].address)] = windows[i]
    var gone = []
    for (var a in _prevOpen) if (!now[a]) gone.push(_prevOpen[a])
    // Snapshot plain data: the toplevel object dies with the window.
    var next = ({})
    for (var b in now) {
      var w = now[b]
      next[b] = { address: w.address, key: w.key, browserName: w.browserName, glyph: w.glyph,
                  webApp: w.webApp, site: w.site, title: w.title, workspace: w.workspace }
    }
    _prevOpen = next
    if (gone.length === 0) return

    var list = closedWindows.slice()
    var added = false
    for (var g = 0; g < gone.length; g++) {
      var addr = Model.normAddress(gone[g].address)
      if (_noClosedCard[addr]) {
        skipClosedCard(addr, false)
        continue
      }
      var snap = findSnapshot(gone[g])
      if (!snap || !(snap.window.tabCount > 0)) continue
      list = list.filter(function(c) { return Model.normAddress(c.address) !== addr })
      list.unshift({
        address: gone[g].address, key: gone[g].key, browserName: gone[g].browserName,
        glyph: gone[g].glyph, webApp: gone[g].webApp, site: gone[g].site,
        title: gone[g].title || snap.window.title, workspace: gone[g].workspace,
        closedAt: new Date().toISOString(),
        sessionId: snap.session.id, sessionName: snap.session.name, savedAt: snap.session.savedAt,
        windowIndex: snap.window.index, tabCount: snap.window.tabCount
      })
      added = true
    }
    if (added) setClosed(list.slice(0, closedLimit))
  }

  onWindowsChanged: trackClosures()

  // Drop closed windows whose session was deleted.
  onSessionsChanged: {
    if (!loaded) return
    var list = closedWindows.filter(function(c) { return sessionById(c.sessionId) !== null })
    if (list.length !== closedWindows.length) setClosed(list)
  }

  function setClosed(list) {
    closedWindows = list
    if (_closedLoaded) closedFile.setText(JSON.stringify(list, null, 1) + "\n")
    gcThumbs()
  }

  function dismissClosed(address) {
    var addr = Model.normAddress(address)
    setClosed(closedWindows.filter(function(c) { return Model.normAddress(c.address) !== addr }))
  }

  function clearClosed() { setClosed([]) }

  function restoreClosed(address) {
    var addr = Model.normAddress(address)
    for (var i = 0; i < closedWindows.length; i++) {
      var c = closedWindows[i]
      if (Model.normAddress(c.address) !== addr) continue
      restoreSession(c.sessionId, c.windowIndex)
      dismissClosed(address)
      return
    }
  }

  // Keep pictures only for open and closed-but-shown windows.
  function gcThumbs() {
    if (!loaded) return
    var keep = []
    for (var i = 0; i < windows.length; i++) keep.push(Model.normAddress(windows[i].address))
    for (var j = 0; j < closedWindows.length; j++) keep.push(Model.normAddress(closedWindows[j].address))
    Quickshell.execDetached(["python3", helper, "thumbs-gc"].concat(keep))
  }

  FileView {
    id: closedFile
    path: root.dataDir + "/closed.json"
    atomicWrites: true
    printErrors: false
    onLoaded: {
      try {
        var list = JSON.parse(text())
        if (Array.isArray(list)) root.closedWindows = list.slice(0, root.closedLimit)
      } catch (e) {}
      root._closedLoaded = true
    }
    onLoadFailed: root._closedLoaded = true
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

  // Open a saved session's tabs (or one window's) as new tabs in an open window.
  function restoreInto(id, windowIndex, address) {
    var args = ["restore", String(id), "--into", String(address)]
    if (windowIndex !== undefined && windowIndex !== null && windowIndex >= 0) args.push("--window", String(windowIndex))
    runAction("restoreInto", args)
  }

  // Move every tab of one window into another, then close the first.
  function moveTabs(srcAddress, dstAddress) {
    // Its tabs live on in the target window, so it leaves no grayed card.
    skipClosedCard(srcAddress, true)
    runAction("move", ["move-tabs", String(srcAddress), String(dstAddress), "--keep", String(autosaveKeep)])
  }

  // Save one window as its own session, then close it (no grayed card: it
  // reopens from the saved sessions).
  function removeWindow(address) {
    skipClosedCard(address, true)
    runAction("remove", ["remove-window", String(address)])
  }

  // Close tabs: [{address, url, index}] (duplicates).
  function closeTabs(items) {
    if (!items || items.length === 0) return
    runAction("closeTabs", ["close-tabs", JSON.stringify(items), "--progress"])
  }

  // ----- sharing -----
  property var shareTargets: ({ localsend: false, usb: [], clipboard: false })
  property var importCandidates: []
  property bool importScanning: importProcess.running

  function loadShareTargets() { if (!targetsProcess.running) targetsProcess.running = true }
  function loadImportable() { if (!importProcess.running) importProcess.running = true }

  // via: "localsend" | "gmail" | "usb" | "clipboard"
  function shareSession(id, via, device) {
    var args = ["share", String(id), "--via", via]
    if (device) args.push("--device", String(device))
    runAction("share", args)
  }

  function importSession(path) { runAction("import", ["import", String(path)]) }

  // Focus a window and switch to one of its tabs (see goto-tab in the helper).
  function gotoTab(address, url, title) {
    if (!address) return
    runAction("goto", ["goto-tab", String(address), String(url || ""), String(title || "")])
  }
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
  property var _lastArgs: []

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
    _lastArgs = next.args
    if (next.kind !== "autosave") busyAction = next.kind
    actionProcess.command = ["python3", helper].concat(next.args)
    actionProcess.running = true
  }

  function setMessage(text, isError) {
    message = text
    messageIsError = !!isError
    messageTimer.restart()
  }

  // For actions that run after the window has closed.
  function notify(title, body) {
    Quickshell.execDetached(["notify-send", "-a", "Browser Sessions", "-i", "web-browser", title, body || ""])
  }

  function handleActionResult(kind, exitCode, out, err) {
    busyAction = ""
    var data = null
    try { data = JSON.parse(out) } catch (e) { data = null }
    var errText = String(err || "").trim().split("\n").pop()
    if (exitCode !== 0 || !data) {
      if (kind === "move" || kind === "remove") skipClosedCard(_lastArgs[1], false)
      if (kind === "goto") notify("Could not switch tab", errText)
      else if (kind === "closeTabs") notify("Could not close tabs", errText)
      else if (kind === "move") notify("Could not move tabs", errText)
      else if (kind === "remove") notify("Could not remove the window", errText)
      else if (kind === "restoreInto") notify("Could not open tabs", errText)
      else if (kind !== "autosave") setMessage(String(err || "").trim().split("\n").pop() || (kind + " failed"), true)
      else console.warn("[browser-sessions] autosave failed: " + err)
    } else if (kind === "save") {
      setMessage(data.saved ? "Saved “" + data.name + "”" : data.reason, !data.saved)
    } else if (kind === "restore") {
      var parts = [Model.plural(data.windowsOpened, "window") + " opened"]
      if (data.tabsSkipped > 0) parts.push(data.tabsSkipped + " internal pages skipped")
      if (data.errors && data.errors.length) parts.push(data.errors.join("; "))
      setMessage(parts.join(" · "), data.errors && data.errors.length > 0)
    } else if (kind === "goto") {
      // The window has closed by now, so say it on the desktop.
      if (!data.ok) Quickshell.execDetached(["notify-send", "-a", "Browser Sessions", "-i", "web-browser",
                                             "Could not switch tab", data.reason || "Unknown error"])
    } else if (kind === "closeTabs") {
      noteClosedTabs(data.windows)
      // The helper's progress notification already shows the result.
      if (!data.notified) {
        var msg = Model.plural(data.closed, "duplicate tab") + " closed"
        notify(msg, data.problems && data.problems.length ? data.problems.join("; ") : "")
      }
      laterRefresh.restart()
    } else if (kind === "move") {
      if (!data.ok) notify("Could not move tabs", data.reason)
      else notify(Model.plural(data.moved, "tab") + " moved",
                  data.closedSource ? "The original window was closed. A snapshot from before the move is in the saved sessions."
                                    : "The original window was left open because the browser has not confirmed the new tabs yet.")
      if (!data.ok || !data.closedSource) skipClosedCard(_lastArgs[1], false)
      laterRefresh.restart()
    } else if (kind === "remove") {
      if (!data.ok) {
        skipClosedCard(_lastArgs[1], false)
        notify("Could not remove the window", data.reason)
      } else {
        setMessage("Window removed · saved as “" + data.name + "”", false)
      }
      laterRefresh.restart()
    } else if (kind === "restoreInto") {
      if (data.errors && data.errors.length) notify("Could not open tabs", data.errors.join("; "))
      else notify(Model.plural(data.tabsOpened, "tab") + " opened", data.tabsSkipped > 0 ? data.tabsSkipped + " internal pages skipped" : "")
    } else if (kind === "share") {
      if (data.via === "localsend") setMessage("LocalSend is open with the session: choose a nearby device", false)
      else if (data.via === "gmail") setMessage("Gmail is open: attach the session files from the folder shown", false)
      else if (data.via === "clipboard") setMessage("Links copied to the clipboard", false)
      else if (data.via === "usb") setMessage("Copied to " + data.label + " in “Browser Sessions”", false)
    } else if (kind === "import") {
      setMessage("Imported “" + data.name + "”", false)
      loadImportable()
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
        root.liveBrowsers = root.applyClosedPending(data.live.browsers || [])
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

  // Session files are written a few seconds behind the browser.
  Timer {
    id: laterRefresh
    interval: 4000
    onTriggered: root.refresh()
  }

  // Re-read the session files until they list the closed tabs as gone.
  Timer {
    id: pendingRefresh
    interval: 3000
    repeat: true
    onTriggered: {
      if (root._closedPending.length === 0) stop()
      else root.refresh()
    }
  }

  Process {
    id: targetsProcess
    command: ["python3", root.helper, "share-targets"]
    stdout: StdioCollector { id: targetsOut; waitForEnd: true }
    onExited: function(exitCode) {
      if (exitCode !== 0) return
      try { root.shareTargets = JSON.parse(targetsOut.text) } catch (e) {}
    }
  }

  Process {
    id: importProcess
    command: ["python3", root.helper, "importable"]
    stdout: StdioCollector { id: importOut; waitForEnd: true }
    onExited: function(exitCode) {
      if (exitCode !== 0) return
      try { root.importCandidates = JSON.parse(importOut.text) } catch (e) {}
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
    // Reopen the most recently closed browser window from its saved session.
    function reopenClosed(): string {
      if (root.closedWindows.length === 0) return "none"
      root.restoreClosed(root.closedWindows[0].address)
      return "ok"
    }
    function refresh(): string { root.refresh(); return "ok" }
    function summary(): string {
      return JSON.stringify({ windows: root.browserWindowCount, tabs: root.liveTabCount, sessions: root.sessions.length,
                              closed: root.closedWindows.map(function(c) { return c.title + " [" + c.sessionId + ":" + c.windowIndex + "]" }) })
    }
  }

  Component.onCompleted: refresh()
}
