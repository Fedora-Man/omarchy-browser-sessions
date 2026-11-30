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

  function hoverThumb(on, thumbItem, data, closed) {
    if (on) {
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
    previewShown = false
    previewThumb = null
  }

  onOpenedChanged: if (!opened) hidePreview()

  Timer { id: previewDelay; interval: 350; onTriggered: root.showPendingPreview() }
  // A short grace period lets the pointer move to a neighbouring picture
  // without the preview collapsing in between.
  Timer { id: previewHide; interval: 120; onTriggered: if (!root._pendingPreview) root.hidePreview() }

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
  }

  // ----- shell contract -----
  function open(payloadJson) {
    if (!root.service && root.shell && typeof root.shell.serviceFor === "function")
      root.service = root.shell.serviceFor(root.pluginId)
    root.opened = true
    root.pendingConfirm = ""
    root.renamingSession = ""
    root.sessionsOpen = false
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
            if (root.renamingSession !== "") { root.renamingSession = ""; root.focusSearch() }
            else if (root.searching) searchField.text = ""
            else if (root.sessionsOpen) root.sessionsOpen = false
            else root.close()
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
            visible: !root.searching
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
              width: windowsFlick.width
              spacing: Style.space(14)

              SectionLabel { text: "OPEN WINDOWS" }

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

                  Text {
                    textFormat: Text.PlainText
                    text: (group.modelData.webApp
                        ? "WEB APPS  ·  " + Model.plural(group.modelData.windows.length, "app")
                        : group.modelData.glyph + "  " + group.modelData.name.toUpperCase()
                          + "  ·  " + Model.plural(group.modelData.windows.length, "window")
                          + (group.modelData.tabs >= 0 ? "  ·  " + Model.plural(group.modelData.tabs, "tab") : ""))
                        + (group.modelData.closed.length > 0 ? "  ·  " + group.modelData.closed.length + " closed" : "")
                    color: root.dim
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                    font.letterSpacing: 0.5
                  }

                  Flow {
                    id: cardFlow
                    width: parent.width
                    spacing: Style.space(10)
                    // As many ~260px columns as fit, stretched to fill.
                    readonly property int columns: Math.max(1, Math.floor((width + spacing) / (Style.space(260) + spacing)))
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
                          + (rrow.modelData.workspace ? "  \u00b7  Workspace " + rrow.modelData.workspace : "")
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
  // the center of the window. It takes no input, so clicks still reach the card
  // underneath (focus / restore).
  component HoverPreview: Item {
    id: hp
    anchors.fill: parent
    visible: opacity > 0
    opacity: root.previewShown ? 1 : 0
    Behavior on opacity { NumberAnimation { duration: Style.duration(120) } }

    readonly property var info: root.previewData || ({})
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

      Column {
        id: caption
        anchors.left: parent.left
        anchors.right: parent.right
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
          text: {
            var d = hp.info
            var parts = []
            if (root.previewClosed) parts.push("Closed  \u00b7  click to restore")
            if (d.webApp) parts.push(d.site)
            if (d.workspace) parts.push("Workspace " + d.workspace)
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
    foreground: root.foreground
    bordered: true
    hasCursor: cardMouse.containsMouse
    implicitHeight: thumb.height + info.implicitHeight + Style.space(24)

    MouseArea {
      id: cardMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: root.focusAndClose(wcard.win.address)
    }

    Rectangle {
      id: thumb
      HoverHandler {
        onHoveredChanged: root.hoverThumb(hovered, thumb, wcard.win, false)
      }
      x: Style.space(8)
      y: Style.space(8)
      width: parent.width - Style.space(16)
      height: Math.round(width * 10 / 16)
      radius: Math.max(0, root.cornerRadius - 2)
      color: root.subtle
      clip: true

      ScreencopyView {
        id: preview
        anchors.centerIn: parent
        width: implicitWidth
        height: implicitHeight
        // Capture only while the window is open.
        captureSource: root.opened && wcard.win.toplevel ? wcard.win.toplevel.wayland : null
        live: root.opened
        paintCursor: false
        constraintSize: Qt.size(thumb.width, thumb.height)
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
      anchors.right: thumb.right
      anchors.top: thumb.bottom
      anchors.topMargin: Style.space(8)
      spacing: Style.space(3)

      Text {
        textFormat: Text.PlainText
        width: parent.width
        text: wcard.win.title || "(untitled)"
        color: root.foreground
        font.family: root.fontFamily
        font.pixelSize: Style.font.body
        elide: Text.ElideRight
      }

      Text {
        textFormat: Text.PlainText
        width: parent.width
        text: {
          var parts = []
          if (wcard.win.webApp) parts.push(wcard.win.site)
          if (wcard.win.workspace !== "") parts.push("Workspace " + wcard.win.workspace)
          if (!wcard.win.webApp) {
            if (wcard.win.tabCount >= 0) parts.push(Model.plural(wcard.win.tabCount, "tab"))
            else parts.push(root.svc.loaded ? "? tabs" : "…")
          }
          return parts.join("  ·  ")
        }
        color: root.dim
        font.family: root.fontFamily
        font.pixelSize: Style.font.bodySmall
        elide: Text.ElideRight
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
    implicitHeight: cthumb.height + cinfo.implicitHeight + Style.space(24)

    MouseArea {
      id: closedMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: root.confirmOrRun(ccard.key, (ccard.entry.tabCount || 0) > root.svc.confirmTabThreshold,
          function() { root.svc.restoreClosed(ccard.entry.address) })
    }

    Rectangle {
      id: cthumb
      HoverHandler {
        onHoveredChanged: root.hoverThumb(hovered, cthumb, ccard.entry, true)
      }
      x: Style.space(8)
      y: Style.space(8)
      width: parent.width - Style.space(16)
      height: Math.round(width * 10 / 16)
      radius: Math.max(0, root.cornerRadius - 2)
      color: root.subtle
      clip: true

      Image {
        id: lastPicture
        anchors.fill: parent
        fillMode: Image.PreserveAspectFit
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
      anchors.topMargin: Style.space(8)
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

  component SessionRow: CursorSurface {
    id: srow
    property var session: ({})
    readonly property string sid: String(session.id || "")
    readonly property bool expanded: root.expandedSession === sid
    readonly property bool renaming: root.renamingSession === sid
    foreground: root.foreground
    bordered: true
    implicitHeight: body.implicitHeight + Style.space(16)

    Column {
      id: body
      x: Style.space(10)
      y: Style.space(8)
      width: parent.width - Style.space(20)
      spacing: Style.space(4)

      Row {
        width: parent.width
        spacing: Style.space(6)
        visible: !srow.renaming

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
          visible: !!srow.session.auto
          anchors.verticalCenter: parent.verticalCenter
          width: visible ? badgeText.implicitWidth + Style.space(10) : 0
          height: badgeText.implicitHeight + Style.space(2)
          radius: height / 2
          color: root.subtle
          Text {
            id: badgeText
            textFormat: Text.PlainText
            anchors.centerIn: parent
            text: "auto"
            color: root.dim
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
          }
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
        text: Model.relativeTime(srow.session.savedAt, root.svc.nowMs) + "  ·  " + Model.absoluteTime(srow.session.savedAt)
        color: root.dim
        font.family: root.fontFamily
        font.pixelSize: Style.font.bodySmall
        elide: Text.ElideRight
      }

      Text {
        textFormat: Text.PlainText
        width: parent.width
        text: {
          var s = srow.session
          var parts = [(s.browsers || []).join(", "), Model.plural(s.windowCount || 0, "window"), Model.plural(s.tabCount || 0, "tab")]
          if (s.webAppCount > 0) parts.push(Model.plural(s.webAppCount, "web app"))
          if (s.pinnedCount > 0) parts.push(s.pinnedCount + " pinned")
          return parts.join("  ·  ")
        }
        color: root.foreground
        font.family: root.fontFamily
        font.pixelSize: Style.font.bodySmall
        elide: Text.ElideRight
      }

      Text {
        textFormat: Text.PlainText
        visible: (srow.session.topDomains || []).length > 0
        width: parent.width
        text: (srow.session.topDomains || []).join("  ·  ")
        color: root.dim
        font.family: root.fontFamily
        font.pixelSize: Style.font.caption
        elide: Text.ElideRight
      }

      Flow {
        width: parent.width
        spacing: Style.space(6)
        topPadding: Style.space(4)

        Button {
          readonly property string key: "restore:" + srow.sid
          text: root.pendingConfirm === key ? "Open " + Model.plural(srow.session.tabCount || 0, "tab") + "?" : "Restore"
          iconText: "󰑓"
          foreground: root.foreground
          bordered: true
          active: root.pendingConfirm === key
          onClicked: root.confirmOrRun(key, (srow.session.tabCount || 0) > root.svc.confirmTabThreshold,
              function() { root.svc.restoreSession(srow.sid, -1) })
        }
        Button {
          visible: ((srow.session.windowCount || 0) + (srow.session.webAppCount || 0)) > 1
          text: srow.expanded ? "Hide windows" : "Windows"
          iconText: srow.expanded ? "󰅃" : "󰅀"
          foreground: root.foreground
          onClicked: root.expandedSession = srow.expanded ? "" : srow.sid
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
              anchors.right: wbtn.left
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
                    + (wrow.modelData.workspace ? "  ·  was on workspace " + wrow.modelData.workspace : "")
                color: root.dim
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                elide: Text.ElideRight
              }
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
