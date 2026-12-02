import QtQuick
import QtQuick.Controls
import QtQuick.Effects
import Quickshell
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// The Browser Sessions window: the plugin's overlay entry point. The shell
// loads it on first summon (bar icon click or IPC open/toggle), injects
// `shell` and the shared `service`, and calls open()/close().
Item {
  id: root

  readonly property string pluginId: "fedoraman.browser-sessions"

  property var shell: null
  property var service: null
  property bool opened: false

  readonly property var svc: service || placeholder

  // Shares the [menu] surface tokens, like Omarchy's clipboard and emoji
  // overlays, so themes style it consistently.
  readonly property color background: Commons.Color.menu.background
  readonly property color foreground: Commons.Color.menu.text
  readonly property color border: Commons.Color.menu.border
  readonly property var borderSpec: Border.surfaceSpec("menu", "border", border, Math.max(1, Style.space(2)))
  readonly property color scrim: Commons.Color.menu.scrim
  readonly property color urgent: Commons.Color.urgent
  readonly property color accent: Commons.Color.accent
  readonly property color dim: Qt.rgba(foreground.r, foreground.g, foreground.b, 0.6)
  readonly property color subtle: Qt.rgba(foreground.r, foreground.g, foreground.b, 0.07)
  readonly property string fontFamily: Style.font.family
  readonly property int cornerRadius: Style.cornerRadius

  // ----- view state -----
  property string expandedSession: ""
  property string renamingSession: ""
  property string pendingConfirm: ""   // "<action>:<sessionId>[:<window>]"
  // Saved sessions + autosave live in a drawer so the window grid gets the
  // full width.
  property bool sessionsOpen: false
  // Duplicate tabs view, replacing the grid.
  property bool showDuplicates: false
  property string dupScope: "all"      // "all" | "window" | "site"
  // Choosing a target window: {kind: "move", address, title} or
  // {kind: "restore", sid, windowIndex, label}.
  property var pick: null
  property string sharingSession: ""
  property bool importOpen: false

  // ----- tab search -----
  property string query: ""
  property int selectedResult: 0
  readonly property bool searching: query.trim() !== ""

  function focusSearch() { searchField.forceActiveFocus() }

  // Every open tab, flattened: from the browsers' session files.
  readonly property var allTabs: {
    var out = []
    var bs = svc.liveBrowsers
    for (var i = 0; i < bs.length; i++) {
      var b = bs[i]
      var info = Model.browserByKey(b.key)
      for (var j = 0; j < (b.windows || []).length; j++) {
        var w = b.windows[j]
        for (var k = 0; k < (w.tabs || []).length; k++) {
          var t = w.tabs[k]
          out.push({
            title: t.title || t.url, url: t.url, pinned: !!t.pinned, index: k, active: k === w.selected,
            address: w.address || "", workspace: w.workspace || "", windowTitle: w.title || "",
            tabCount: (w.tabs || []).length, webApp: !!w.webApp,
            browserName: b.name, glyph: info ? info.glyph : "󰖟"
          })
        }
      }
    }
    return out
  }

  // Tabs whose title or URL contain every word of the query; title matches first.
  readonly property var tabResults: {
    if (!searching) return []
    var q = query.trim().toLowerCase()
    var words = q.split(/\s+/)
    var scored = []
    for (var i = 0; i < allTabs.length; i++) {
      var t = allTabs[i]
      var title = String(t.title).toLowerCase()
      var hay = title + " " + String(t.url).toLowerCase()
      var all = true
      for (var w = 0; w < words.length; w++) if (hay.indexOf(words[w]) === -1) { all = false; break }
      if (!all) continue
      var score = title.indexOf(q) === 0 ? 0 : (title.indexOf(q) !== -1 ? 1 : 2)
      scored.push({ score: score, order: i, tab: t })
    }
    scored.sort(function(a, b) { return a.score - b.score || a.order - b.order })
    var out = []
    for (var j = 0; j < scored.length && j < 200; j++) out.push(scored[j].tab)
    return out
  }

  onTabResultsChanged: if (selectedResult >= tabResults.length) selectedResult = Math.max(0, tabResults.length - 1)

  function moveResult(delta) {
    if (tabResults.length === 0) return
    selectedResult = Math.max(0, Math.min(tabResults.length - 1, selectedResult + delta))
    resultsView.positionViewAtIndex(selectedResult, ListView.Contain)
  }

  function activateResult(i) {
    var r = tabResults[i]
    if (!r || !r.address) return
    root.close()
    root.svc.gotoTab(r.address, r.url, r.title)
  }

  function gotoTabEntry(t) {
    if (!t || !t.address) return
    root.close()
    root.svc.gotoTab(t.address, t.url, t.title)
  }

  // ----- duplicate tabs -----
  // Groups of open tabs showing the same page (see Model.dupKey), across all
  // windows or within each window, or every tab of the same site
  // (Model.siteOf). For pages one copy is kept: a pinned one, else the one a
  // window is showing, else the first. Pinned tabs are never closed.
  function duplicateGroupsFor(scope) {
    var groups = ({}), order = []
    for (var i = 0; i < allTabs.length; i++) {
      var t = allTabs[i]
      if (t.webApp) continue
      var k = scope === "site" ? Model.siteOf(t.url) : Model.dupKey(t.url)
      if (!k) continue
      if (scope === "window") k += "|" + (t.address || ("?" + t.windowTitle))
      if (!groups[k]) { groups[k] = { key: k, tabs: [] }; order.push(k) }
      groups[k].tabs.push(t)
    }
    var out = []
    for (var j = 0; j < order.length; j++) {
      var g = groups[order[j]]
      if (g.tabs.length < 2) continue
      // A site group keeps nothing: closing it closes all its tabs.
      var keep = scope === "site" ? -1 : 0
      if (keep === 0) {
        for (var a = 0; a < g.tabs.length; a++) if (g.tabs[a].pinned) { keep = a; break }
        if (!g.tabs[keep].pinned)
          for (var b = 0; b < g.tabs.length; b++) if (g.tabs[b].active) { keep = b; break }
      }
      var extras = [], seen = ({}), nWindows = 0
      for (var c = 0; c < g.tabs.length; c++) {
        var tc = g.tabs[c]
        var wk = tc.address || ("?" + tc.windowTitle)
        if (!seen[wk]) { seen[wk] = true; nWindows++ }
        if (c !== keep && !tc.pinned && tc.address) extras.push(tc)
      }
      out.push({ key: g.key, site: scope === "site",
                 title: scope === "site" ? g.key : g.tabs[keep].title,
                 url: scope === "site" ? g.key : g.tabs[keep].url, tabs: g.tabs,
                 keep: keep, extras: extras, windowCount: nWindows })
    }
    out.sort(function(x, y) { return y.tabs.length - x.tabs.length })
    return out
  }

  function extraCount(groups) {
    var n = 0
    for (var i = 0; i < groups.length; i++) n += groups[i].extras.length
    return n
  }

  readonly property var duplicatesAll: duplicateGroupsFor("all")
  readonly property var duplicateGroups: dupScope === "all" ? duplicatesAll : duplicateGroupsFor(dupScope)
  readonly property int duplicateCount: extraCount(duplicatesAll)

  function closeExtras(groups) {
    var items = []
    for (var i = 0; i < groups.length; i++)
      for (var j = 0; j < groups[i].extras.length; j++) {
        var e = groups[i].extras[j]
        items.push({ address: e.address, url: e.url, index: e.index })
      }
    if (items.length === 0) return
    // The browser needs keyboard focus to close tabs.
    root.close()
    root.svc.closeTabs(items)
  }

  function toggleDuplicates() {
    root.showDuplicates = !root.showDuplicates
    if (root.showDuplicates) {
      searchField.text = ""
      root.sessionsOpen = false
      root.pick = null
    }
  }

  // ----- choosing a target window -----
  // Ask, then save the window as its own session and close it.
  function removeWindow(win) {
    root.confirmOrRun("remove:" + win.address, true, function() {
      root.hidePreview()
      root.svc.removeWindow(win.address)
    })
  }

  function startMove(win) {
    hidePreview()
    searchField.text = ""
    root.showDuplicates = false
    root.sessionsOpen = false
    root.pick = { kind: "move", address: win.address, title: win.title }
  }

  function startRestoreInto(sid, windowIndex, label) {
    hidePreview()
    searchField.text = ""
    root.showDuplicates = false
    root.sessionsOpen = false
    root.pick = { kind: "restore", sid: sid, windowIndex: windowIndex, label: label }
  }

  function isPickSource(win) {
    return root.pick !== null && root.pick.kind === "move"
        && Model.normAddress(root.pick.address) === Model.normAddress(win.address)
  }

  function choosePickTarget(win) {
    var p = root.pick
    if (!p || win.webApp || isPickSource(win)) return
    root.pick = null
    root.close()
    if (p.kind === "move") root.svc.moveTabs(p.address, win.address)
    else root.svc.restoreInto(p.sid, p.windowIndex, win.address)
  }

  function clip(text, n) {
    var t = String(text || "")
    return t.length > n ? t.slice(0, n - 1) + "\u2026" : t
  }

  // "https://www.example.com/a/b?c" -> "example.com/a/b?c"
  function shortUrl(url) {
    return String(url || "").replace(/^[a-z]+:\/\//i, "").replace(/^www\./, "")
  }

  // ----- hover preview -----
  // Hovering a window picture grows a larger preview out of it.
  property var previewThumb: null      // the hovered thumbnail Item
  property var previewData: null       // window (open) or closed entry
  property bool previewClosed: false
  property bool previewShown: false
  property var _pendingPreview: null
  // The pointer is on the open preview: it stays open, and the cards under it
  // do not take over.
  property bool previewFrameHovered: false

  function hoverThumb(on, thumbItem, data, closed) {
    if (on) {
      if (previewShown && previewFrameHovered) return
      _pendingPreview = { thumb: thumbItem, data: data, closed: closed }
      // Already showing one: switch straight away; otherwise wait a moment
      // so sweeping the pointer across the grid does not flash previews.
      if (previewShown) showPendingPreview()
      else previewDelay.restart()
    } else if (_pendingPreview && _pendingPreview.thumb === thumbItem) {
      _pendingPreview = null
      previewDelay.stop()
      previewHide.restart()
    }
  }

  function showPendingPreview() {
    previewHide.stop()
    var p = _pendingPreview
    if (!p || !root.opened) return
    previewThumb = p.thumb
    previewData = p.data
    previewClosed = p.closed
    previewShown = true
  }

  function hidePreview() {
    _pendingPreview = null
    previewDelay.stop()
    previewHide.stop()
    previewShown = false
    previewThumb = null
    previewFrameHovered = false
  }

  function setPreviewFrameHovered(hovered) {
    previewFrameHovered = hovered
    if (!hovered) previewHide.restart()
  }

  onOpenedChanged: if (!opened) hidePreview()

  Timer { id: previewDelay; interval: 350; onTriggered: root.showPendingPreview() }
  // A grace period lets the pointer travel from the picture to the preview (or
  // to a neighbouring picture) without the preview collapsing in between.
  Timer { id: previewHide; interval: 300; onTriggered: if (!root._pendingPreview && !root.previewFrameHovered) root.hidePreview() }

  QtObject {
    id: placeholder
    property var windows: []
    property var liveBrowsers: []
    property var sessions: []
    property var helperErrors: []
    property var settings: ({})
    property bool loaded: false
    property bool refreshing: false
    property string busyAction: ""
    property string message: ""
    property bool messageIsError: false
    property double nowMs: Date.now()
    property int liveTabCount: 0
    property int browserWindowCount: 0
    property var lastAutosave: null
    property var closedWindows: []
    property int thumbVersion: 0
    function thumbPath(a) { return "" }
    function noteThumbSaved() {}
    function dismissClosed(a) {}
    function clearClosed() {}
    function restoreClosed(a) {}
    property bool autosaveEnabled: false
    property int autosaveMinutes: 30
    property int autosaveKeep: 10
    property int confirmTabThreshold: 30
    function refresh() {}
    function focusWindow(a) {}
    function saveNow(n) {}
    function restoreSession(id, w) {}
    function deleteSession(id) {}
    function renameSession(id, n) {}
    property var shareTargets: ({ localsend: false, usb: [], clipboard: false })
    property var importCandidates: []
    property bool importScanning: false
    function loadShareTargets() {}
    function loadImportable() {}
    function shareSession(id, via, device) {}
    function importSession(path) {}
    function restoreInto(id, w, a) {}
    function moveTabs(s, d) {}
    function removeWindow(a) {}
    function closeTabs(items) {}
    function gotoTab(a, u, t) {}
  }

  // ----- shell contract -----
  function open(payloadJson) {
    if (!root.service && root.shell && typeof root.shell.serviceFor === "function")
      root.service = root.shell.serviceFor(root.pluginId)
    root.opened = true
    root.pendingConfirm = ""
    root.renamingSession = ""
    root.sessionsOpen = false
    root.showDuplicates = false
    root.pick = null
    root.sharingSession = ""
    root.importOpen = false
    searchField.text = ""
    root.svc.refresh()
    Qt.callLater(function() { root.focusSearch() })
  }

  function close() { root.opened = false }
  function toggle() { if (root.opened) root.close(); else root.open("{}") }

  // ----- helpers -----
  function confirmOrRun(key, needsConfirm, run) {
    if (!needsConfirm || pendingConfirm === key) {
      pendingConfirm = ""
      run()
    } else {
      pendingConfirm = key
      confirmReset.restart()
    }
  }

  function persistSetting(key, value) {
    if (!root.shell || typeof root.shell.updateEntryInline !== "function") return
    var current = root.svc.settings || ({})
    var entry = { id: root.pluginId }
    for (var k in current) if (k !== "id") entry[k] = current[k]
    entry[key] = value
    root.shell.updateEntryInline(root.pluginId, entry)
  }

  function focusAndClose(address) {
    root.svc.focusWindow(address)
    root.close()
  }

  // Windows grouped by browser, web apps last.
  readonly property var groups: {
    var list = svc.windows
    var out = []
    var byKey = ({})
    for (var i = 0; i < list.length; i++) {
      var w = list[i]
      // A window with no pages left (all its tabs moved away) is not shown.
      if (w.tabCount === 0) continue
      var g = byKey[w.key]
      if (!g) {
        g = { key: w.key, name: w.browserName, glyph: w.glyph, webApp: w.webApp, windows: [], closed: [], tabs: -1 }
        byKey[w.key] = g
        out.push(g)
      }
      g.windows.push(w)
    }
    var closed = svc.closedWindows
    for (var c = 0; c < closed.length; c++) {
      var cw = closed[c]
      if (!(cw.tabCount > 0)) continue
      var cg = byKey[cw.key]
      if (!cg) {
        cg = { key: cw.key, name: cw.browserName, glyph: cw.glyph, webApp: cw.webApp, windows: [], closed: [], tabs: -1 }
        byKey[cw.key] = cg
        out.push(cg)
      }
      cg.closed.push(cw)
    }
    // Web apps last.
    out.sort(function(a, b) { return (a.webApp ? 1 : 0) - (b.webApp ? 1 : 0) })
    var live = svc.liveBrowsers
    for (var j = 0; j < out.length; j++) {
      var total = -1
      for (var k = 0; k < live.length; k++)
        if (live[k].key === out[j].key) total = (total < 0 ? 0 : total) + (live[k].tabCount || 0)
      out[j].tabs = total
    }
    return out
  }

  readonly property int webAppCount: svc.windows.length - svc.browserWindowCount
  readonly property string summaryText: {
    var parts = [Model.plural(svc.browserWindowCount, "window")]
    if (svc.loaded) parts.push(Model.plural(svc.liveTabCount, "tab"))
    if (webAppCount > 0) parts.push(Model.plural(webAppCount, "web app"))
    parts.push(Model.plural(svc.sessions.length, "saved session"))
    return parts.join("  ·  ")
  }

  Timer {
    interval: 10000
    repeat: true
    running: root.opened
    onTriggered: root.svc.refresh()
  }

  Timer {
    id: confirmReset
    interval: 4000
    onTriggered: root.pendingConfirm = ""
  }

  OverlayWindow {
    id: overlay
    shown: root.opened
    WlrLayershell.namespace: "omarchy-browser-sessions"

    Rectangle {
      anchors.fill: parent
      color: root.scrim
    }

    MouseArea {
      anchors.fill: parent
      onClicked: root.close()
    }

    BorderSurface {
      id: card
      width: Math.min(Style.space(1280), overlay.width - Style.gapsOut * 2)
      height: Math.min(Style.space(820), overlay.height - Style.gapsOut * 2)
      radius: root.cornerRadius
      anchors.centerIn: parent
      color: root.background
      borderSpec: root.borderSpec
      padding: Style.spacing.panelPadding

      MouseArea { anchors.fill: parent; onClicked: {} }

      HoverPreview { z: 100 }

      Item {
        id: keyCatcher
        anchors.fill: parent
        anchors.margins: card.padding
        focus: true

        Keys.onPressed: function(event) {
          var ctrl = (event.modifiers & Qt.ControlModifier) !== 0
          if (event.key === Qt.Key_Escape) {
            if (root.pick !== null) root.pick = null
            else if (root.renamingSession !== "") { root.renamingSession = ""; root.focusSearch() }
            else if (root.searching) searchField.text = ""
            else if (root.showDuplicates) root.showDuplicates = false
            else if (root.sessionsOpen) root.sessionsOpen = false
            else root.close()
            event.accepted = true
          } else if (ctrl && event.key === Qt.Key_D) {
            // Ctrl+Shift+D: the search field keeps plain Ctrl+D (delete).
            root.toggleDuplicates()
            event.accepted = true
          } else if (ctrl && event.key === Qt.Key_L) {
            root.sessionsOpen = !root.sessionsOpen
            event.accepted = true
          } else if (ctrl && event.key === Qt.Key_S) {
            root.svc.saveNow("")
            event.accepted = true
          } else if (ctrl && event.key === Qt.Key_R) {
            root.svc.refresh()
            event.accepted = true
          } else if (root.searching && (event.key === Qt.Key_Down || event.key === Qt.Key_Up
                                         || event.key === Qt.Key_PageDown || event.key === Qt.Key_PageUp)) {
            var step = event.key === Qt.Key_Down ? 1 : event.key === Qt.Key_Up ? -1
                : event.key === Qt.Key_PageDown ? 8 : -8
            root.moveResult(step)
            event.accepted = true
          }
        }

        // ---------- header ----------
        Item {
          id: header
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.top: parent.top
          height: Math.max(titleCol.implicitHeight, headerButtons.implicitHeight)

          Text {
            id: headerIcon
            textFormat: Text.PlainText
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            text: "󰖟"
            color: root.foreground
            font.family: root.fontFamily
            font.pixelSize: Style.font.display
          }

          Column {
            id: titleCol
            anchors.left: headerIcon.right
            anchors.leftMargin: Style.space(12)
            anchors.right: headerButtons.left
            anchors.rightMargin: Style.space(12)
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(2)

            Text {
              textFormat: Text.PlainText
              text: "Browser Sessions"
              color: root.foreground
              font.family: root.fontFamily
              font.pixelSize: Style.font.heading
              font.weight: Font.DemiBold
            }
            Text {
              textFormat: Text.PlainText
              width: parent.width
              text: root.summaryText
              color: root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.bodySmall
              elide: Text.ElideRight
            }
          }

          Row {
            id: headerButtons
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(8)

            Button {
              visible: root.duplicateCount > 0 || root.showDuplicates
              text: "Duplicates  " + root.duplicateCount
              iconText: "󰆏"
              foreground: root.foreground
              bordered: true
              active: root.showDuplicates
              tooltipText: "Tabs open more than once (Ctrl+Shift+D)"
              onClicked: root.toggleDuplicates()
            }
            Button {
              text: root.svc.busyAction === "save" ? "Saving…" : "Save session"
              iconText: "󰆓"
              foreground: root.foreground
              bordered: true
              tooltipText: "Save all open browser windows (Ctrl+S)"
              onClicked: root.svc.saveNow("")
            }
            Button {
              text: "Sessions" + (root.svc.sessions.length > 0 ? "  " + root.svc.sessions.length : "")
              iconText: "󰋚"
              foreground: root.foreground
              bordered: true
              active: root.sessionsOpen
              tooltipText: "Saved sessions and autosave (Ctrl+L)"
              onClicked: root.sessionsOpen = !root.sessionsOpen
            }
            Button {
              iconText: "󰑐"
              iconSpinning: root.svc.refreshing
              foreground: root.foreground
              tooltipText: "Refresh (Ctrl+R)"
              onClicked: root.svc.refresh()
            }
            Button {
              iconText: "󰅖"
              foreground: root.foreground
              tooltipText: "Close (Esc)"
              onClicked: root.close()
            }
          }
        }

        TextField {
          id: searchField
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.top: header.bottom
          anchors.topMargin: Style.space(12)
          foreground: root.foreground
          placeholderText: "󰍉  Search tabs in all windows\u2026"
          onTextChanged: { root.query = text; root.selectedResult = 0; root.hidePreview() }
          onAccepted: root.activateResult(root.selectedResult)
        }

        Text {
          id: statusLine
          textFormat: Text.PlainText
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.top: searchField.bottom
          anchors.topMargin: Style.space(8)
          visible: text !== ""
          text: root.svc.message !== "" ? root.svc.message
              : (root.svc.helperErrors.length ? "Could not read: " + root.svc.helperErrors.join("; ") : "")
          color: root.svc.messageIsError || root.svc.message === "" ? root.urgent : root.dim
          font.family: root.fontFamily
          font.pixelSize: Style.font.bodySmall
          elide: Text.ElideRight
        }

        Rectangle {
          id: headerRule
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.top: statusLine.visible ? statusLine.bottom : searchField.bottom
          anchors.topMargin: Style.space(12)
          height: 1
          color: root.subtle
        }

        // ---------- body: windows grid (full width) + sessions drawer ----------
        Item {
          id: bodyArea
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.top: headerRule.bottom
          anchors.topMargin: Style.space(12)
          anchors.bottom: parent.bottom

          readonly property real drawerWidth: Math.max(Style.space(340), Math.min(Style.space(420), width * 0.4))

          // ----- open windows -----
          Flickable {
            id: windowsFlick
            visible: !root.searching && !root.showDuplicates
            onMovingChanged: if (moving) root.hidePreview()
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            anchors.right: parent.right
            contentWidth: width
            contentHeight: windowsCol.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            flickableDirection: Flickable.VerticalFlick
            interactive: contentHeight > height
            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

            Column {
              id: windowsCol
              width: windowsFlick.width - Style.space(8)
              spacing: Style.space(20)

              Rectangle {
                visible: root.pick !== null
                width: parent.width
                height: visible ? Math.max(pickText.implicitHeight, pickCancel.implicitHeight) + Style.space(16) : 0
                radius: root.cornerRadius
                color: root.subtle
                border.width: 1
                border.color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.4)

                Text {
                  id: pickText
                  textFormat: Text.PlainText
                  anchors.left: parent.left
                  anchors.leftMargin: Style.space(12)
                  anchors.right: pickCancel.left
                  anchors.rightMargin: Style.space(12)
                  anchors.verticalCenter: parent.verticalCenter
                  text: !root.pick ? ""
                      : root.pick.kind === "move"
                        ? "󰁔  Click the window to move the tabs of \u201c" + root.pick.title + "\u201d into. The original window closes once they arrive."
                        : "󰁔  Click the window to open the tabs of \u201c" + root.pick.label + "\u201d in."
                  color: root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.body
                  wrapMode: Text.WordWrap
                }
                Button {
                  id: pickCancel
                  anchors.right: parent.right
                  anchors.rightMargin: Style.space(8)
                  anchors.verticalCenter: parent.verticalCenter
                  text: "Cancel"
                  foreground: root.foreground
                  bordered: true
                  onClicked: root.pick = null
                }
              }

              Text {
                textFormat: Text.PlainText
                visible: root.svc.windows.length === 0 && root.svc.closedWindows.length === 0
                text: "No browser windows are open."
                color: root.dim
                font.family: root.fontFamily
                font.pixelSize: Style.font.body
              }

              Repeater {
                model: root.groups

                Column {
                  id: group
                  required property var modelData
                  width: windowsCol.width
                  spacing: Style.space(8)

                  GroupHeading {
                    width: parent.width
                    glyph: group.modelData.webApp ? "󰖟" : group.modelData.glyph
                    title: group.modelData.webApp ? "Web apps" : group.modelData.name
                    detail: {
                      var d = group.modelData
                      var parts = [d.webApp ? Model.plural(d.windows.length, "app") : Model.plural(d.windows.length, "window")]
                      if (!d.webApp && d.tabs >= 0) parts.push(Model.plural(d.tabs, "tab"))
                      if (d.closed.length > 0) parts.push(d.closed.length + " closed")
                      return parts.join("  \u00b7  ")
                    }
                  }

                  Flow {
                    id: cardFlow
                    width: parent.width
                    spacing: Style.space(12)
                    // As many columns as fit, stretched to fill: browser windows
                    // get wider cards than web apps.
                    readonly property real minCard: Style.space(group.modelData.webApp ? 220 : 300)
                    readonly property int columns: Math.max(1, Math.floor((width + spacing) / (minCard + spacing)))
                    readonly property real cardWidth: (width - spacing * (columns - 1)) / columns

                    Repeater {
                      model: group.modelData.windows
                      WindowCard {
                        required property var modelData
                        width: cardFlow.cardWidth
                        win: modelData
                      }
                    }

                    Repeater {
                      model: group.modelData.closed
                      ClosedCard {
                        required property var modelData
                        width: cardFlow.cardWidth
                        entry: modelData
                      }
                    }
                  }
                }
              }
            }
          }

          // ----- duplicate tabs -----
          Item {
            id: dupView
            anchors.fill: parent
            visible: root.showDuplicates && !root.searching

            readonly property int extras: root.extraCount(root.duplicateGroups)

            Item {
              id: dupHeader
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.top: parent.top
              height: Math.max(dupLabel.implicitHeight, dupControls.implicitHeight)

              SectionLabel {
                id: dupLabel
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                text: root.duplicateGroups.length === 0 ? (root.dupScope === "site" ? "NO SITE HAS SEVERAL TABS" : "NO DUPLICATE TABS")
                    : root.dupScope === "site"
                      ? (Model.plural(root.duplicateGroups.length, "site") + " with several tabs").toUpperCase()
                      : (Model.plural(root.duplicateGroups.length, "page") + " open more than once  \u00b7  "
                         + Model.plural(dupView.extras, "extra tab")).toUpperCase()
              }

              Row {
                id: dupControls
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: Style.space(6)

                Button {
                  text: "All windows"
                  foreground: root.foreground
                  active: root.dupScope === "all"
                  tooltipText: "The same page open anywhere"
                  onClicked: root.dupScope = "all"
                }
                Button {
                  text: "Same window"
                  foreground: root.foreground
                  active: root.dupScope === "window"
                  tooltipText: "The same page open twice in one window"
                  onClicked: root.dupScope = "window"
                }
                Button {
                  text: "Same site"
                  foreground: root.foreground
                  active: root.dupScope === "site"
                  tooltipText: "All tabs of the same website (e.g. mail.google.com and docs.google.com)"
                  onClicked: root.dupScope = "site"
                }
                Button {
                  readonly property string key: "dup:all"
                  visible: dupView.extras > 0 && root.dupScope !== "site"
                  text: root.pendingConfirm === key ? "Close " + Model.plural(dupView.extras, "tab") + "?" : "Close all extra copies"
                  foreground: root.pendingConfirm === key ? root.urgent : root.foreground
                  bordered: true
                  active: root.pendingConfirm === key
                  onClicked: root.confirmOrRun(key, true, function() { root.closeExtras(root.duplicateGroups) })
                }
              }
            }

            Text {
              id: dupHint
              textFormat: Text.PlainText
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.top: dupHeader.bottom
              anchors.topMargin: Style.space(6)
              text: root.dupScope === "site"
                  ? (root.duplicateGroups.length === 0 ? "Every site has only one tab open."
                     : "Tabs grouped by website, most tabs first. Closing a site closes all of its tabs except pinned ones.")
                  : root.duplicateGroups.length === 0
                  ? (root.dupScope === "all" ? "Every open tab shows a different page." : "No window has the same page open twice.")
                  : "One copy of each page is kept: a pinned one, else the one on screen. Tabs are closed with the browser's own shortcuts, so leave the keyboard alone for a moment."
              color: root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              wrapMode: Text.WordWrap
            }

            ListView {
              id: dupList
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.top: dupHint.bottom
              anchors.topMargin: Style.space(10)
              anchors.bottom: parent.bottom
              clip: true
              spacing: Style.space(8)
              boundsBehavior: Flickable.StopAtBounds
              model: root.duplicateGroups
              ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
              delegate: DupGroup {
                required property var modelData
                width: dupList.width - Style.space(8)
                group: modelData
              }
            }
          }

          // ----- tab search results -----
          Item {
            anchors.fill: parent
            visible: root.searching

            SectionLabel {
              id: resultsLabel
              text: root.tabResults.length === 0
                  ? "NO TABS MATCH"
                  : (root.tabResults.length >= 200 ? "200+" : root.tabResults.length) + " TABS MATCH  \u00b7  \u2191\u2193 to choose  \u00b7  Enter to go"
            }

            ListView {
              id: resultsView
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.top: resultsLabel.bottom
              anchors.topMargin: Style.space(10)
              anchors.bottom: parent.bottom
              clip: true
              spacing: Style.space(2)
              boundsBehavior: Flickable.StopAtBounds
              model: root.tabResults
              currentIndex: root.selectedResult
              ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

              delegate: CursorSurface {
                id: rrow
                required property var modelData
                required property int index
                width: resultsView.width - Style.space(8)
                implicitHeight: rcol.implicitHeight + Style.space(14)
                foreground: root.foreground
                hasCursor: rrow.index === root.selectedResult
                opacity: rrow.modelData.address ? 1 : 0.55

                MouseArea {
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: rrow.modelData.address ? Qt.PointingHandCursor : Qt.ArrowCursor
                  onEntered: root.selectedResult = rrow.index
                  onClicked: root.activateResult(rrow.index)
                }

                Text {
                  id: rglyph
                  textFormat: Text.PlainText
                  anchors.left: parent.left
                  anchors.leftMargin: Style.space(10)
                  anchors.verticalCenter: parent.verticalCenter
                  width: Style.space(20)
                  text: rrow.modelData.glyph
                  color: root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.title
                }

                Column {
                  id: rcol
                  anchors.left: rglyph.right
                  anchors.leftMargin: Style.space(10)
                  anchors.right: rwhere.left
                  anchors.rightMargin: Style.space(14)
                  anchors.verticalCenter: parent.verticalCenter
                  spacing: Style.space(2)

                  Text {
                    textFormat: Text.PlainText
                    width: parent.width
                    text: (rrow.modelData.pinned ? "\ud83d\udccc " : "") + rrow.modelData.title
                    color: root.foreground
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.body
                    elide: Text.ElideRight
                  }
                  Text {
                    textFormat: Text.PlainText
                    width: parent.width
                    text: root.shortUrl(rrow.modelData.url)
                    color: root.dim
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                    elide: Text.ElideMiddle
                  }
                }

                Column {
                  id: rwhere
                  anchors.right: parent.right
                  anchors.rightMargin: Style.space(12)
                  anchors.verticalCenter: parent.verticalCenter
                  width: Math.min(Style.space(320), parent.width * 0.34)
                  spacing: Style.space(2)

                  Text {
                    textFormat: Text.PlainText
                    width: parent.width
                    horizontalAlignment: Text.AlignRight
                    text: rrow.modelData.webApp ? rrow.modelData.browserName + " web app"
                        : (rrow.modelData.active ? "Current tab" : "Tab " + (rrow.modelData.index + 1) + " of " + rrow.modelData.tabCount)
                          + (rrow.modelData.workspace ? "  \u00b7  " + Model.workspaceLabel(rrow.modelData.workspace) : "")
                    color: root.dim
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                    elide: Text.ElideLeft
                  }
                  Text {
                    textFormat: Text.PlainText
                    width: parent.width
                    horizontalAlignment: Text.AlignRight
                    text: rrow.modelData.address ? "in \u201c" + rrow.modelData.windowTitle + "\u201d" : "window not identified yet"
                    color: root.dim
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                    elide: Text.ElideRight
                  }
                }
              }
            }
          }

          // Clicking the grid while the drawer is open closes the drawer.
          MouseArea {
            anchors.fill: parent
            visible: root.sessionsOpen
            onClicked: root.sessionsOpen = false
            Rectangle {
              anchors.fill: parent
              color: root.background
              opacity: root.sessionsOpen ? 0.35 : 0
              Behavior on opacity { NumberAnimation { duration: Style.duration(160) } }
            }
          }

          // ----- saved sessions + autosave drawer -----
          Rectangle {
            id: drawer
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            width: bodyArea.drawerWidth
            x: root.sessionsOpen ? bodyArea.width - width : bodyArea.width + Style.space(24)
            visible: x < bodyArea.width
            color: root.background
            radius: root.cornerRadius
            border.width: 1
            border.color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.2)
            Behavior on x { NumberAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic } }

            MouseArea { anchors.fill: parent; onClicked: {} }

          Flickable {
            id: sessionsFlick
            anchors.fill: parent
            anchors.margins: Style.space(12)
            contentWidth: width
            contentHeight: sessionsCol.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            flickableDirection: Flickable.VerticalFlick
            interactive: contentHeight > height
            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

            Column {
              id: sessionsCol
              width: sessionsFlick.width - Style.space(6)
              spacing: Style.space(8)

              SectionLabel { text: "SAVED SESSIONS" }

              Button {
                text: root.importOpen ? "Hide shared sessions" : "Import a shared session\u2026"
                iconText: "󰇚"
                foreground: root.foreground
                bordered: true
                tooltipText: "Session files received with LocalSend (Downloads) or on a USB drive"
                onClicked: {
                  root.importOpen = !root.importOpen
                  if (root.importOpen) root.svc.loadImportable()
                }
              }

              Column {
                visible: root.importOpen
                width: parent.width
                spacing: Style.space(6)

                Text {
                  textFormat: Text.PlainText
                  width: parent.width
                  visible: text !== ""
                  text: root.svc.importScanning && root.svc.importCandidates.length === 0
                      ? "Looking in Downloads and on USB drives\u2026"
                      : (root.svc.importCandidates.length === 0
                         ? "No shared session files (*.browser-session.json) in Downloads or on USB drives." : "")
                  color: root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.bodySmall
                  wrapMode: Text.WordWrap
                }

                Repeater {
                  model: root.svc.importCandidates
                  Item {
                    id: irow
                    required property var modelData
                    width: parent.width
                    implicitHeight: Math.max(itext.implicitHeight, ibtn.implicitHeight)

                    Column {
                      id: itext
                      anchors.left: parent.left
                      anchors.right: ibtn.left
                      anchors.rightMargin: Style.space(8)
                      anchors.verticalCenter: parent.verticalCenter
                      Text {
                        textFormat: Text.PlainText
                        width: parent.width
                        text: irow.modelData.name
                        color: root.foreground
                        font.family: root.fontFamily
                        font.pixelSize: Style.font.bodySmall
                        elide: Text.ElideRight
                      }
                      Text {
                        textFormat: Text.PlainText
                        width: parent.width
                        text: irow.modelData.source + "  \u00b7  " + Model.plural(irow.modelData.windowCount, "window")
                            + "  \u00b7  " + Model.plural(irow.modelData.tabCount, "tab")
                            + (irow.modelData.savedAt ? "  \u00b7  saved " + Model.absoluteTime(irow.modelData.savedAt) : "")
                        color: root.dim
                        font.family: root.fontFamily
                        font.pixelSize: Style.font.caption
                        elide: Text.ElideRight
                      }
                    }
                    Button {
                      id: ibtn
                      anchors.right: parent.right
                      anchors.verticalCenter: parent.verticalCenter
                      text: irow.modelData.imported ? "Import again" : "Import"
                      foreground: root.foreground
                      bordered: !irow.modelData.imported
                      onClicked: root.svc.importSession(irow.modelData.path)
                    }
                  }
                }
              }

              Text {
                textFormat: Text.PlainText
                visible: root.svc.loaded && root.svc.sessions.length === 0
                width: parent.width
                text: "No saved sessions yet. Use “Save session” to snapshot every open browser window."
                color: root.dim
                font.family: root.fontFamily
                font.pixelSize: Style.font.body
                wrapMode: Text.WordWrap
              }

              Repeater {
                model: root.svc.sessions
                SessionRow {
                  required property var modelData
                  width: sessionsCol.width
                  session: modelData
                }
              }

              Text {
                textFormat: Text.PlainText
                visible: root.svc.sessions.length > 0
                width: parent.width
                text: "Restore reopens each window with its tabs. Page history, form data and pinned state are not restored."
                color: root.dim
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                wrapMode: Text.WordWrap
              }

              Item { width: 1; height: Style.space(8) }
              SectionLabel { text: "AUTOSAVE" }

              Toggle {
                width: parent.width
                label: "Autosave sessions"
                description: root.svc.lastAutosave
                    ? "Last autosave " + Model.relativeTime(root.svc.lastAutosave.savedAt, root.svc.nowMs) + ". Skipped when nothing changed."
                    : "Saves a snapshot on a timer. Skipped when nothing changed."
                checked: root.svc.autosaveEnabled
                foreground: root.foreground
                onClicked: root.persistSetting("autosaveEnabled", !root.svc.autosaveEnabled)
              }

              NumberField {
                visible: root.svc.autosaveEnabled
                label: "Every (minutes)"
                from: 5
                to: 1440
                stepSize: 5
                value: root.svc.autosaveMinutes
                foreground: root.foreground
                fontFamily: root.fontFamily
                onModified: function(v) { root.persistSetting("autosaveMinutes", v) }
              }

              NumberField {
                visible: root.svc.autosaveEnabled
                label: "Autosaves to keep"
                from: 1
                to: 100
                value: root.svc.autosaveKeep
                foreground: root.foreground
                fontFamily: root.fontFamily
                onModified: function(v) { root.persistSetting("autosaveKeep", v) }
              }
            }
          }
          }
        }
      }
    }
  }

  // ======================================================================

  // A larger copy of the hovered window picture, grown from the thumbnail to
  // the center of the window. It stays open while the pointer is on it (or on
  // the picture that opened it), hides the cards underneath from the pointer,
  // and acts like its card: click to focus (or restore), with buttons to go to
  // the window or move its tabs.
  component HoverPreview: Item {
    id: hp
    anchors.fill: parent
    visible: opacity > 0
    opacity: root.previewShown ? 1 : 0
    Behavior on opacity { NumberAnimation { duration: Style.duration(120) } }

    readonly property var info: root.previewData || ({})
    readonly property bool canMove: !root.previewClosed && !info.webApp && info.tabCount > 0

    function activate(secondary) {
      var d = hp.info
      if (root.previewClosed) {
        if (root.pick !== null) return
        root.confirmOrRun("closed:" + d.address, (d.tabCount || 0) > root.svc.confirmTabThreshold,
            function() { root.hidePreview(); root.svc.restoreClosed(d.address) })
      } else if (root.pick !== null) {
        root.hidePreview()
        root.choosePickTarget(d)
      } else if (secondary) {
        if (hp.canMove) root.startMove(d)
      } else {
        root.hidePreview()
        root.focusAndClose(d.address)
      }
    }
    readonly property real targetW: Math.min(Style.space(760), width * 0.6)
    readonly property real targetH: Math.round(targetW * 10 / 16) + caption.implicitHeight + Style.space(20)

    // Thumbnail rect in this item's coordinates; recomputed on each show.
    property rect from: Qt.rect(0, 0, 0, 0)
    // Always centered in the window; it grows out of the hovered thumbnail.
    readonly property rect to: Qt.rect(Math.round((width - targetW) / 2), Math.round((height - targetH) / 2), targetW, targetH)

    Connections {
      target: root
      function onPreviewThumbChanged() {
        if (!root.previewThumb) return
        var r = root.previewThumb.mapToItem(hp, 0, 0, root.previewThumb.width, root.previewThumb.height)
        var wasShown = frame.width > 0 && hp.opacity > 0
        hp.from = Qt.rect(r.x, r.y, r.width, r.height)
        if (!wasShown) {
          // Start at the thumbnail, then grow.
          frame.animate = false
          frame.x = r.x; frame.y = r.y; frame.width = r.width; frame.height = r.height
          frame.animate = true
        }
        frame.x = hp.to.x; frame.y = hp.to.y; frame.width = hp.to.width; frame.height = hp.to.height
      }
    }

    Rectangle {
      id: frame
      property bool animate: true
      radius: root.cornerRadius
      color: root.background
      border.width: Math.max(1, Style.space(2))
      border.color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.35)
      clip: true

      Behavior on x { enabled: frame.animate; NumberAnimation { duration: Style.duration(140); easing.type: Easing.OutCubic } }
      Behavior on y { enabled: frame.animate; NumberAnimation { duration: Style.duration(140); easing.type: Easing.OutCubic } }
      Behavior on width { enabled: frame.animate; NumberAnimation { duration: Style.duration(140); easing.type: Easing.OutCubic } }
      Behavior on height { enabled: frame.animate; NumberAnimation { duration: Style.duration(140); easing.type: Easing.OutCubic } }

      HoverHandler {
        blocking: true
        enabled: root.previewShown
        onHoveredChanged: root.setPreviewFrameHovered(hovered)
      }

      MouseArea {
        anchors.fill: parent
        enabled: root.previewShown
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        cursorShape: Qt.PointingHandCursor
        onClicked: function(mouse) { hp.activate(mouse.button === Qt.RightButton) }
      }

      Item {
        id: bigArea
        x: Style.space(6)
        y: Style.space(6)
        width: parent.width - Style.space(12)
        height: Math.max(0, parent.height - caption.implicitHeight - Style.space(20))
        clip: true

        ScreencopyView {
          id: bigLive
          anchors.centerIn: parent
          width: implicitWidth
          height: implicitHeight
          visible: !root.previewClosed
          captureSource: root.previewShown && !root.previewClosed && hp.info.toplevel ? hp.info.toplevel.wayland : null
          live: root.previewShown && !root.previewClosed
          paintCursor: false
          constraintSize: Qt.size(Math.max(1, bigArea.width), Math.max(1, bigArea.height))
        }

        Image {
          id: bigPicture
          anchors.fill: parent
          visible: root.previewClosed
          fillMode: Image.PreserveAspectFit
          asynchronous: true
          cache: false
          source: root.previewShown && root.previewClosed && hp.info.address
              ? "file://" + root.svc.thumbPath(hp.info.address) + "?v=" + root.svc.thumbVersion : ""
          opacity: 0.75
          layer.enabled: true
          layer.effect: MultiEffect { saturation: -1.0 }
        }
      }

      Row {
        id: previewActions
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.margins: Style.space(10)
        spacing: Style.space(6)
        visible: root.pick === null

        Button {
          readonly property bool confirming: root.pendingConfirm === "remove:" + (hp.info.address || "")
          visible: !root.previewClosed && hp.info.tabCount > 0
          text: confirming ? "Save and close?" : "Remove"
          iconText: "󰅖"
          foreground: root.foreground
          active: confirming
          tooltipText: "Save this window as a session, then close it"
          onClicked: root.removeWindow(hp.info)
        }
        Button {
          visible: hp.canMove
          text: "Move tabs\u2026"
          iconText: "󰁔"
          foreground: root.foreground
          tooltipText: "Move this window's tabs into another window"
          onClicked: root.startMove(hp.info)
        }
        Button {
          readonly property string key: "closed:" + (hp.info.address || "")
          text: root.previewClosed
              ? (root.pendingConfirm === key ? "Open " + Model.plural(hp.info.tabCount || 0, "tab") + "?" : "Restore")
              : "Go to window"
          iconText: root.previewClosed ? "󰑓" : "󰭎"
          foreground: root.foreground
          bordered: true
          active: root.pendingConfirm === key
          onClicked: hp.activate(false)
        }
      }

      Column {
        id: caption
        anchors.left: parent.left
        anchors.right: previewActions.visible ? previewActions.left : parent.right
        anchors.rightMargin: Style.space(10)
        anchors.bottom: parent.bottom
        anchors.margins: Style.space(10)
        spacing: Style.space(2)

        Text {
          textFormat: Text.PlainText
          width: parent.width
          text: hp.info.title || "(untitled)"
          color: root.foreground
          font.family: root.fontFamily
          font.pixelSize: Style.font.body
          elide: Text.ElideRight
        }
        Text {
          textFormat: Text.PlainText
          width: parent.width
          visible: !!hp.info.url
          text: hp.info.url || ""
          color: root.dim
          font.family: root.fontFamily
          font.pixelSize: Style.font.bodySmall
          elide: Text.ElideMiddle
        }
        Text {
          textFormat: Text.PlainText
          width: parent.width
          text: {
            var d = hp.info
            var parts = []
            if (root.previewClosed) parts.push("Closed")
            if (d.webApp) parts.push(d.site)
            if (d.workspace) parts.push(Model.workspaceLabel(d.workspace))
            if (!d.webApp && d.tabCount >= 0) parts.push(Model.plural(d.tabCount, "tab"))
            return parts.join("  \u00b7  ")
          }
          color: root.dim
          font.family: root.fontFamily
          font.pixelSize: Style.font.bodySmall
          elide: Text.ElideRight
        }
      }
    }
  }

  component GroupHeading: Item {
    id: gh
    property string glyph: ""
    property string title: ""
    property string detail: ""
    implicitHeight: Math.max(ghGlyph.implicitHeight, ghTitle.implicitHeight)

    Text {
      id: ghGlyph
      textFormat: Text.PlainText
      anchors.left: parent.left
      anchors.verticalCenter: parent.verticalCenter
      text: gh.glyph
      color: root.foreground
      font.family: root.fontFamily
      font.pixelSize: Style.font.title
    }
    Text {
      id: ghTitle
      textFormat: Text.PlainText
      anchors.left: ghGlyph.right
      anchors.leftMargin: Style.space(8)
      anchors.verticalCenter: parent.verticalCenter
      text: gh.title
      color: root.foreground
      font.family: root.fontFamily
      font.pixelSize: Style.font.subtitle
      font.weight: Font.DemiBold
    }
    Text {
      id: ghDetail
      textFormat: Text.PlainText
      anchors.left: ghTitle.right
      anchors.leftMargin: Style.space(10)
      anchors.verticalCenter: parent.verticalCenter
      text: gh.detail
      color: root.dim
      font.family: root.fontFamily
      font.pixelSize: Style.font.bodySmall
    }
    Rectangle {
      anchors.left: ghDetail.right
      anchors.leftMargin: Style.space(14)
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      height: 1
      color: root.subtle
    }
  }

  component SectionLabel: Text {
    textFormat: Text.PlainText
    color: root.dim
    font.family: root.fontFamily
    font.pixelSize: Style.font.caption
    font.weight: Font.DemiBold
    font.letterSpacing: 1
  }

  component WindowCard: CursorSurface {
    id: wcard
    property var win: ({})
    readonly property bool canMove: !win.webApp && win.tabCount > 0
    foreground: root.foreground
    bordered: true
    hasCursor: cardMouse.containsMouse
    implicitHeight: thumb.height + info.implicitHeight + Style.space(26)

    MouseArea {
      id: cardMouse
      anchors.fill: parent
      hoverEnabled: true
      acceptedButtons: Qt.LeftButton | Qt.RightButton
      cursorShape: Qt.PointingHandCursor
      onClicked: function(mouse) {
        if (root.pick !== null) root.choosePickTarget(wcard.win)
        else if (mouse.button === Qt.RightButton) { if (wcard.canMove) root.startMove(wcard.win) }
        else root.focusAndClose(wcard.win.address)
      }
    }

    Rectangle {
      id: thumb
      HoverHandler {
        onHoveredChanged: root.hoverThumb(hovered, thumb, wcard.win, false)
      }
      x: Style.space(6)
      y: Style.space(6)
      width: parent.width - Style.space(12)
      height: Math.round(width * 10 / 16)
      radius: Math.max(0, root.cornerRadius - 2)
      color: root.subtle
      clip: true

      // Fills the picture (no bars beside narrow or wide windows), cropped from
      // the top so the page header stays in view. The hover preview shows all.
      ScreencopyView {
        id: preview
        readonly property real ratio: sourceSize.width > 0 && sourceSize.height > 0
            ? sourceSize.width / sourceSize.height : thumb.width / Math.max(1, thumb.height)
        readonly property bool wider: ratio > thumb.width / Math.max(1, thumb.height)
        width: wider ? Math.round(thumb.height * ratio) : thumb.width
        height: wider ? thumb.height : Math.round(thumb.width / ratio)
        x: Math.round((thumb.width - width) / 2)
        y: 0
        // Capture only while the window is open.
        captureSource: root.opened && wcard.win.toplevel ? wcard.win.toplevel.wayland : null
        live: root.opened
        paintCursor: false
        constraintSize: Qt.size(width, height)
      }

      // Keep a picture of the window on disk, so it can still be shown
      // (grayed) after the window closes.
      Timer {
        interval: 1500
        repeat: true
        triggeredOnStart: false
        running: root.opened && preview.hasContent && wcard.win.address !== ""
        onTriggered: {
          interval = 10000
          var path = root.svc.thumbPath(wcard.win.address)
          if (!path) return
          preview.grabToImage(function(result) {
            if (result.saveToFile(path)) root.svc.noteThumbSaved()
          })
        }
      }

      // While choosing a target window.
      Rectangle {
        anchors.fill: parent
        visible: root.pick !== null
        color: Qt.rgba(root.background.r, root.background.g, root.background.b,
                       root.isPickSource(wcard.win) || wcard.win.webApp ? 0.75 : (wcard.hasCursor ? 0.1 : 0.35))
        Rectangle {
          anchors.centerIn: parent
          width: pickHint.implicitWidth + Style.space(20)
          height: pickHint.implicitHeight + Style.space(10)
          radius: height / 2
          color: Qt.rgba(root.background.r, root.background.g, root.background.b, 0.9)
          border.width: 1
          border.color: wcard.hasCursor && !root.isPickSource(wcard.win) && !wcard.win.webApp ? root.foreground : root.subtle
          Text {
            id: pickHint
            textFormat: Text.PlainText
            anchors.centerIn: parent
            text: root.isPickSource(wcard.win) ? "Moving from here"
                : wcard.win.webApp ? "Web app"
                : (root.pick && root.pick.kind === "move" ? "󰁔  Move tabs here" : "󰁔  Open tabs here")
            color: root.foreground
            font.family: root.fontFamily
            font.pixelSize: Style.font.bodySmall
          }
        }
      }

      // The page the window is showing, as an address strip over a fade.
      Rectangle {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        visible: !!wcard.win.url && root.pick === null
        height: urlRow.implicitHeight + Style.space(22)
        gradient: Gradient {
          GradientStop { position: 0.0; color: Qt.rgba(root.background.r, root.background.g, root.background.b, 0) }
          GradientStop { position: 0.55; color: Qt.rgba(root.background.r, root.background.g, root.background.b, 0.85) }
          GradientStop { position: 1.0; color: Qt.rgba(root.background.r, root.background.g, root.background.b, 0.95) }
        }
        Row {
          id: urlRow
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.bottom: parent.bottom
          anchors.leftMargin: Style.space(10)
          anchors.rightMargin: Style.space(10)
          anchors.bottomMargin: Style.space(7)
          spacing: Style.space(6)
          Text {
            id: urlIcon
            textFormat: Text.PlainText
            anchors.verticalCenter: parent.verticalCenter
            text: /^https:/i.test(wcard.win.url || "") ? "󰌾" : "󰖟"
            color: root.dim
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
          }
          Text {
            textFormat: Text.PlainText
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width - urlIcon.width - parent.spacing
            text: root.shortUrl(wcard.win.url)
            color: root.foreground
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            elide: Text.ElideMiddle
          }
        }
      }

      // Tab count.
      Rectangle {
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.margins: Style.space(6)
        visible: !wcard.win.webApp && root.pick === null
        width: tabsText.implicitWidth + Style.space(14)
        height: tabsText.implicitHeight + Style.space(6)
        radius: height / 2
        color: Qt.rgba(root.background.r, root.background.g, root.background.b, 0.9)
        border.width: 1
        border.color: root.subtle
        Text {
          id: tabsText
          anchors.centerIn: parent
          textFormat: Text.PlainText
          text: "󰓩  " + (wcard.win.tabCount >= 0 ? wcard.win.tabCount : (root.svc.loaded ? "?" : "\u2026"))
          color: root.foreground
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          font.weight: Font.DemiBold
        }
      }

      Text {
        textFormat: Text.PlainText
        anchors.centerIn: parent
        visible: !preview.hasContent
        text: wcard.win.glyph || "󰖟"
        color: root.dim
        font.family: root.fontFamily
        font.pixelSize: Style.font.displayLarge
      }
    }

    Column {
      id: info
      anchors.left: thumb.left
      anchors.right: cardActions.visible ? cardActions.left : thumb.right
      anchors.top: thumb.bottom
      anchors.topMargin: Style.space(9)
      anchors.leftMargin: Style.space(4)
      anchors.rightMargin: Style.space(4)
      spacing: Style.space(3)

      Row {
        width: parent.width
        spacing: Style.space(6)
        // The window that had focus before this one opened.
        Text {
          id: activeDot
          visible: !!wcard.win.activated
          anchors.verticalCenter: parent.verticalCenter
          textFormat: Text.PlainText
          text: "●"
          color: root.accent
          font.pixelSize: Style.font.caption
        }
        Text {
          textFormat: Text.PlainText
          width: parent.width - (activeDot.visible ? activeDot.width + parent.spacing : 0)
          text: wcard.win.title || "(untitled)"
          color: root.foreground
          font.family: root.fontFamily
          font.pixelSize: Style.font.body
          font.weight: Font.Medium
          elide: Text.ElideRight
        }
      }

      Text {
        textFormat: Text.PlainText
        width: parent.width
        text: {
          var parts = []
          // Web apps: the address strip already names the site.
          if (wcard.win.workspace !== "") parts.push(Model.workspaceLabel(wcard.win.workspace))
          if (wcard.win.activated) parts.push("last active")
          return parts.join("  ·  ")
        }
        color: root.dim
        font.family: root.fontFamily
        font.pixelSize: Style.font.bodySmall
        elide: Text.ElideRight
      }
    }

    Row {
      id: cardActions
      anchors.right: thumb.right
      anchors.verticalCenter: info.verticalCenter
      spacing: Style.space(2)
      visible: root.pick === null && (moveButton.visible || removeButton.visible)

      // Move this window's tabs into another window (also: right-click the card).
      Button {
        id: moveButton
        visible: wcard.canMove
        iconText: "󰁔"
        tooltipText: "Move tabs to another window (or right-click the card)"
        foreground: root.foreground
        onClicked: root.startMove(wcard.win)
      }
      // Save this window as a session, then close it.
      Button {
        id: removeButton
        readonly property bool confirming: root.pendingConfirm === "remove:" + wcard.win.address
        visible: wcard.win.tabCount > 0
        iconText: "󰅖"
        text: confirming ? "Save and close?" : ""
        active: confirming
        tooltipText: "Remove: save this window as a session, then close it"
        foreground: root.foreground
        onClicked: root.removeWindow(wcard.win)
      }
    }
  }

  component ClosedCard: CursorSurface {
    id: ccard
    property var entry: ({})
    readonly property string key: "closed:" + entry.address
    readonly property bool confirming: root.pendingConfirm === key
    foreground: root.foreground
    bordered: true
    hasCursor: closedMouse.containsMouse
    implicitHeight: cthumb.height + cinfo.implicitHeight + Style.space(26)
    opacity: root.pick !== null ? 0.4 : 1

    MouseArea {
      id: closedMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: if (root.pick === null) root.confirmOrRun(ccard.key, (ccard.entry.tabCount || 0) > root.svc.confirmTabThreshold,
          function() { root.svc.restoreClosed(ccard.entry.address) })
    }

    Rectangle {
      id: cthumb
      HoverHandler {
        onHoveredChanged: root.hoverThumb(hovered, cthumb, ccard.entry, true)
      }
      x: Style.space(6)
      y: Style.space(6)
      width: parent.width - Style.space(12)
      height: Math.round(width * 10 / 16)
      radius: Math.max(0, root.cornerRadius - 2)
      color: root.subtle
      clip: true

      Image {
        id: lastPicture
        anchors.fill: parent
        fillMode: Image.PreserveAspectCrop
        verticalAlignment: Image.AlignTop
        asynchronous: true
        cache: false
        source: {
          var p = root.svc.thumbPath(ccard.entry.address)
          return p ? "file://" + p + "?v=" + root.svc.thumbVersion : ""
        }
        opacity: 0.45
        layer.enabled: true
        layer.effect: MultiEffect { saturation: -1.0 }
      }

      Text {
        textFormat: Text.PlainText
        anchors.centerIn: parent
        visible: lastPicture.status !== Image.Ready
        text: ccard.entry.glyph || "󰖟"
        color: root.dim
        font.family: root.fontFamily
        font.pixelSize: Style.font.displayLarge
      }

      // Restore hint, centered on the picture.
      Rectangle {
        anchors.centerIn: parent
        width: hint.implicitWidth + Style.space(20)
        height: hint.implicitHeight + Style.space(10)
        radius: height / 2
        color: Qt.rgba(root.background.r, root.background.g, root.background.b, 0.85)
        border.width: 1
        border.color: ccard.confirming ? root.foreground : root.subtle
        Text {
          id: hint
          textFormat: Text.PlainText
          anchors.centerIn: parent
          text: ccard.confirming ? "Open " + Model.plural(ccard.entry.tabCount || 0, "tab") + "?"
              : (ccard.hasCursor ? "󰑓  Restore" : "Closed")
          color: root.foreground
          font.family: root.fontFamily
          font.pixelSize: Style.font.bodySmall
        }
      }

      // Dismiss
      Rectangle {
        anchors.top: parent.top
        anchors.right: parent.right
        anchors.margins: Style.space(6)
        width: Style.space(24)
        height: width
        radius: width / 2
        visible: ccard.hasCursor
        color: Qt.rgba(root.background.r, root.background.g, root.background.b, 0.85)
        Text {
          anchors.centerIn: parent
          textFormat: Text.PlainText
          text: "󰅖"
          color: root.foreground
          font.family: root.fontFamily
          font.pixelSize: Style.font.body
        }
        MouseArea {
          anchors.fill: parent
          cursorShape: Qt.PointingHandCursor
          onClicked: root.svc.dismissClosed(ccard.entry.address)
        }
      }
    }

    Column {
      id: cinfo
      anchors.left: cthumb.left
      anchors.right: cthumb.right
      anchors.top: cthumb.bottom
      anchors.topMargin: Style.space(9)
      anchors.leftMargin: Style.space(4)
      anchors.rightMargin: Style.space(4)
      spacing: Style.space(3)

      Text {
        textFormat: Text.PlainText
        width: parent.width
        text: ccard.entry.title || "(untitled)"
        color: root.dim
        font.family: root.fontFamily
        font.pixelSize: Style.font.body
        elide: Text.ElideRight
      }

      Text {
        textFormat: Text.PlainText
        width: parent.width
        text: {
          var parts = ["Saved " + Model.relativeTime(ccard.entry.savedAt, root.svc.nowMs)]
          if (ccard.entry.webApp) parts.push(ccard.entry.site)
          else parts.push(Model.plural(ccard.entry.tabCount || 0, "tab"))
          parts.push("closed " + Model.relativeTime(ccard.entry.closedAt, root.svc.nowMs))
          return parts.join("  \u00b7  ")
        }
        color: root.dim
        font.family: root.fontFamily
        font.pixelSize: Style.font.bodySmall
        elide: Text.ElideRight
      }
    }
  }

  component DupGroup: CursorSurface {
    id: dg
    property var group: ({ tabs: [], extras: [] })
    foreground: root.foreground
    bordered: true
    implicitHeight: dgCol.implicitHeight + Style.space(16)

    Column {
      id: dgCol
      x: Style.space(12)
      y: Style.space(8)
      width: parent.width - Style.space(24)
      spacing: Style.space(4)

      Item {
        width: parent.width
        implicitHeight: Math.max(dgTitle.implicitHeight, dgClose.implicitHeight)

        Column {
          id: dgTitle
          anchors.left: parent.left
          anchors.right: dgClose.left
          anchors.rightMargin: Style.space(12)
          anchors.verticalCenter: parent.verticalCenter
          spacing: Style.space(2)
          Text {
            textFormat: Text.PlainText
            width: parent.width
            text: dg.group.title || dg.group.url
            color: root.foreground
            font.family: root.fontFamily
            font.pixelSize: Style.font.body
            font.weight: Font.DemiBold
            elide: Text.ElideRight
          }
          Text {
            textFormat: Text.PlainText
            width: parent.width
            text: dg.group.tabs.length + (dg.group.site ? " tabs" : " copies")
                + (dg.group.windowCount > 1 ? " in " + dg.group.windowCount + " windows" : " in one window")
                + (dg.group.site ? "" : "  \u00b7  " + root.shortUrl(dg.group.url))
            color: root.dim
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            elide: Text.ElideMiddle
          }
        }

        Button {
          id: dgClose
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          readonly property string key: "dupgroup:" + dg.group.key
          visible: dg.group.extras.length > 0
          text: dg.group.site
              ? (root.pendingConfirm === key ? "Close " + Model.plural(dg.group.extras.length, "tab") + "?" : "Close " + Model.plural(dg.group.extras.length, "tab"))
              : "Close " + (dg.group.extras.length === 1 ? "extra copy" : dg.group.extras.length + " extra copies")
          foreground: root.pendingConfirm === key ? root.urgent : root.foreground
          bordered: true
          active: root.pendingConfirm === key
          onClicked: root.confirmOrRun(key, dg.group.site, function() { root.closeExtras([dg.group]) })
        }
      }

      Repeater {
        model: dg.group.tabs
        Item {
          id: dgRow
          required property var modelData
          required property int index
          width: dgCol.width
          implicitHeight: Math.max(dgWhere.implicitHeight, dgGo.implicitHeight)

          Text {
            id: dgWhere
            textFormat: Text.PlainText
            anchors.left: parent.left
            anchors.leftMargin: Style.space(8)
            anchors.right: dgGo.left
            anchors.rightMargin: Style.space(8)
            anchors.verticalCenter: parent.verticalCenter
            text: (dg.group.site ? root.clip(dgRow.modelData.title, 70) + "  \u00b7  " : "")
                + (dgRow.index === dg.group.keep ? "Kept  \u00b7  " : "")
                + (dgRow.modelData.pinned ? "Pinned  \u00b7  " : "")
                + (dgRow.modelData.workspace ? Model.workspaceLabel(dgRow.modelData.workspace) + "  \u00b7  " : "")
                + (dgRow.modelData.active ? "on screen" : "tab " + (dgRow.modelData.index + 1) + " of " + dgRow.modelData.tabCount)
                + "  \u00b7  window \u201c" + root.clip(dgRow.modelData.windowTitle, 48) + "\u201d"
            color: dgRow.index === dg.group.keep || dg.group.site ? root.foreground : root.dim
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            elide: Text.ElideRight
          }
          Button {
            id: dgGo
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            visible: !!dgRow.modelData.address
            text: "Go"
            foreground: root.foreground
            onClicked: root.gotoTabEntry(dgRow.modelData)
          }
        }
      }
    }
  }

  component SessionRow: CursorSurface {
    id: srow
    property var session: ({})
    readonly property string sid: String(session.id || "")
    readonly property bool expanded: root.expandedSession === sid
    readonly property bool renaming: root.renamingSession === sid
    foreground: root.foreground
    bordered: true
    implicitHeight: body.implicitHeight + Style.space(20)

    Column {
      id: body
      x: Style.space(12)
      y: Style.space(10)
      width: parent.width - Style.space(24)
      spacing: Style.space(4)

      // Name, badge and age.
      Item {
        width: parent.width
        implicitHeight: nameRow.implicitHeight
        visible: !srow.renaming

        Row {
          id: nameRow
          anchors.left: parent.left
          anchors.right: ageText.left
          anchors.rightMargin: Style.space(8)
          spacing: Style.space(6)

        Text {
          textFormat: Text.PlainText
          width: Math.min(implicitWidth, parent.width - autoBadge.width - Style.space(6))
          text: srow.session.name || srow.sid
          color: root.foreground
          font.family: root.fontFamily
          font.pixelSize: Style.font.subtitle
          font.weight: Font.DemiBold
          elide: Text.ElideRight
        }
        Rectangle {
          id: autoBadge
          visible: !!srow.session.auto || !!srow.session.imported
          anchors.verticalCenter: parent.verticalCenter
          width: visible ? badgeText.implicitWidth + Style.space(10) : 0
          height: badgeText.implicitHeight + Style.space(2)
          radius: height / 2
          color: root.subtle
          Text {
            id: badgeText
            textFormat: Text.PlainText
            anchors.centerIn: parent
            text: srow.session.imported ? "shared" : "auto"
            color: root.dim
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
          }
        }
        }

        Text {
          id: ageText
          textFormat: Text.PlainText
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          text: Model.relativeTime(srow.session.savedAt, root.svc.nowMs)
          color: root.dim
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
        }
      }

      Row {
        visible: srow.renaming
        width: parent.width
        spacing: Style.space(6)
        TextField {
          id: nameField
          width: parent.width - saveName.width - cancelName.width - Style.space(12)
          foreground: root.foreground
          text: srow.session.name || ""
          onAccepted: { root.svc.renameSession(srow.sid, text); root.renamingSession = ""; root.focusSearch() }
          onVisibleChanged: if (visible) { text = srow.session.name || ""; forceActiveFocus(); selectAll() }
        }
        Button {
          id: saveName
          iconText: "󰄬"
          tooltipText: "Save name"
          foreground: root.foreground
          onClicked: { root.svc.renameSession(srow.sid, nameField.text); root.renamingSession = ""; root.focusSearch() }
        }
        Button {
          id: cancelName
          iconText: "󰅖"
          tooltipText: "Cancel"
          foreground: root.foreground
          onClicked: { root.renamingSession = ""; root.focusSearch() }
        }
      }

      Text {
        textFormat: Text.PlainText
        width: parent.width
        text: {
          var s = srow.session
          var parts = [Model.plural(s.tabCount || 0, "tab"), Model.plural(s.windowCount || 0, "window")]
          if (s.webAppCount > 0) parts.push(Model.plural(s.webAppCount, "web app"))
          if (s.pinnedCount > 0) parts.push(s.pinnedCount + " pinned")
          parts.push((s.browsers || []).join(", "))
          return parts.join("  ·  ")
        }
        color: root.foreground
        font.family: root.fontFamily
        font.pixelSize: Style.font.bodySmall
        elide: Text.ElideRight
      }

      Text {
        textFormat: Text.PlainText
        width: parent.width
        // Default names already carry the date and time.
        text: {
          var when = Model.absoluteTime(srow.session.savedAt)
          var hhmm = when.slice(-5)
          var parts = String(srow.session.name || "").indexOf(hhmm) === -1 ? [when] : []
          return parts.concat(srow.session.topDomains || []).join("  ·  ")
        }
        color: root.dim
        font.family: root.fontFamily
        font.pixelSize: Style.font.caption
        elide: Text.ElideRight
      }

      Item {
        width: parent.width
        implicitHeight: Math.max(primaryActions.implicitHeight, iconActions.implicitHeight) + Style.space(6)

      Row {
        id: primaryActions
        anchors.left: parent.left
        anchors.bottom: parent.bottom
        spacing: Style.space(6)

        Button {
          readonly property string key: "restore:" + srow.sid
          // Web app windows count too: each one opens a browser process.
          readonly property int openCount: srow.session.openCount !== undefined
              ? srow.session.openCount : (srow.session.tabCount || 0) + (srow.session.webAppCount || 0)
          text: root.pendingConfirm === key
              ? "Open " + Model.plural(srow.session.tabCount || 0, "tab")
                + ((srow.session.webAppCount || 0) > 0 ? ", " + Model.plural(srow.session.webAppCount, "web app") : "") + "?"
              : "Restore"
          iconText: "󰑓"
          foreground: root.foreground
          bordered: true
          active: root.pendingConfirm === key
          onClicked: root.confirmOrRun(key, openCount > root.svc.confirmTabThreshold,
              function() { root.svc.restoreSession(srow.sid, -1) })
        }
        Button {
          visible: ((srow.session.windowCount || 0) + (srow.session.webAppCount || 0)) > 1
          text: srow.expanded ? "Hide windows" : "Windows"
          iconText: srow.expanded ? "󰅃" : "󰅀"
          foreground: root.foreground
          onClicked: root.expandedSession = srow.expanded ? "" : srow.sid
        }
      }

      Row {
        id: iconActions
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        spacing: Style.space(2)

        Button {
          iconText: "󰁔"
          tooltipText: "Open the tabs in an open window"
          foreground: root.foreground
          onClicked: root.startRestoreInto(srow.sid, -1, srow.session.name || srow.sid)
        }
        Button {
          iconText: "󰒗"
          tooltipText: "Share"
          foreground: root.foreground
          active: root.sharingSession === srow.sid
          onClicked: {
            root.sharingSession = root.sharingSession === srow.sid ? "" : srow.sid
            if (root.sharingSession !== "") root.svc.loadShareTargets()
          }
        }
        Button {
          iconText: "󰏫"
          tooltipText: "Rename"
          foreground: root.foreground
          onClicked: root.renamingSession = srow.sid
        }
        Button {
          readonly property string key: "delete:" + srow.sid
          text: root.pendingConfirm === key ? "Delete?" : ""
          iconText: "󰆴"
          tooltipText: "Delete"
          foreground: root.pendingConfirm === key ? root.urgent : root.foreground
          active: root.pendingConfirm === key
          onClicked: root.confirmOrRun(key, true, function() { root.svc.deleteSession(srow.sid) })
        }
      }
      }

      // Share
      Column {
        visible: root.sharingSession === srow.sid
        width: parent.width
        spacing: Style.space(6)
        topPadding: Style.space(4)

        Text {
          textFormat: Text.PlainText
          width: parent.width
          text: "Sends a session file (import it in Browser Sessions on another computer) and a page of links that opens anywhere."
          color: root.dim
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          wrapMode: Text.WordWrap
        }

        Flow {
          width: parent.width
          spacing: Style.space(6)

          Button {
            visible: !!root.svc.shareTargets.localsend
            text: "LocalSend"
            iconText: "󰒊"
            foreground: root.foreground
            bordered: true
            tooltipText: "Opens LocalSend to pick a nearby device"
            onClicked: root.svc.shareSession(srow.sid, "localsend", "")
          }
          Button {
            text: "Gmail"
            iconText: "󰊫"
            foreground: root.foreground
            bordered: true
            tooltipText: "New Gmail message listing the pages; attach the files with the links"
            onClicked: root.svc.shareSession(srow.sid, "gmail", "")
          }
          Repeater {
            model: root.svc.shareTargets.usb || []
            Button {
              required property var modelData
              text: "USB \u00b7 " + modelData.label
              iconText: "󰕓"
              foreground: root.foreground
              bordered: true
              tooltipText: "Copy to \u201cBrowser Sessions\u201d on " + modelData.label + (modelData.size ? " (" + modelData.size + ")" : "")
              onClicked: root.svc.shareSession(srow.sid, "usb", modelData.device)
            }
          }
          Button {
            visible: !!root.svc.shareTargets.clipboard
            text: "Copy links"
            iconText: "󰌹"
            foreground: root.foreground
            onClicked: root.svc.shareSession(srow.sid, "clipboard", "")
          }
        }

        Text {
          textFormat: Text.PlainText
          width: parent.width
          text: ((root.svc.shareTargets.usb || []).length === 0 ? "Plug in a USB drive to copy the session to it. " : "")
              + "Shared files include every tab's full address, which can contain sign-in tokens."
          color: root.dim
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          wrapMode: Text.WordWrap
        }
      }

      // Per-window restore
      Column {
        visible: srow.expanded
        width: parent.width
        spacing: Style.space(6)
        topPadding: Style.space(4)

        Repeater {
          model: srow.expanded ? (srow.session.windows || []) : []

          Item {
            id: wrow
            required property var modelData
            width: parent.width
            implicitHeight: Math.max(wtext.implicitHeight, wbtn.implicitHeight)

            Column {
              id: wtext
              anchors.left: parent.left
              anchors.right: wintoBtn.left
              anchors.rightMargin: Style.space(8)
              anchors.verticalCenter: parent.verticalCenter
              Text {
                textFormat: Text.PlainText
                width: parent.width
                text: wrow.modelData.title || "(untitled)"
                color: root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.bodySmall
                elide: Text.ElideRight
              }
              Text {
                textFormat: Text.PlainText
                width: parent.width
                text: (wrow.modelData.webApp ? wrow.modelData.browser + " web app" : wrow.modelData.browser + "  ·  " + Model.plural(wrow.modelData.tabCount, "tab"))
                    + (wrow.modelData.workspace ? "  ·  was on " + Model.workspaceLabel(wrow.modelData.workspace).toLowerCase() : "")
                color: root.dim
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                elide: Text.ElideRight
              }
            }

            Button {
              id: wintoBtn
              anchors.right: wbtn.left
              anchors.rightMargin: Style.space(4)
              anchors.verticalCenter: parent.verticalCenter
              visible: !wrow.modelData.webApp
              width: visible ? implicitWidth : 0
              iconText: "󰁔"
              tooltipText: "Open these tabs in an open window"
              foreground: root.foreground
              onClicked: root.startRestoreInto(srow.sid, wrow.modelData.index, wrow.modelData.title || srow.session.name)
            }

            Button {
              id: wbtn
              readonly property string key: "restore:" + srow.sid + ":" + wrow.modelData.index
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              text: root.pendingConfirm === key ? "Open " + wrow.modelData.tabCount + " tabs?" : "Restore"
              foreground: root.foreground
              bordered: true
              active: root.pendingConfirm === key
              onClicked: root.confirmOrRun(key, wrow.modelData.tabCount > root.svc.confirmTabThreshold,
                  function() { root.svc.restoreSession(srow.sid, wrow.modelData.index) })
            }
          }
        }
      }
    }
  }
}
