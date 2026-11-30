import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Wayland
import qs.Commons
import qs.Ui
import "Model.js" as Model

Panel {
  id: root
  moduleName: "fedoraman.browser-sessions"
  ipcTarget: "fedoraman.browser-sessions"
  manageIpc: false

  readonly property color foreground: bar ? bar.foreground : Color.foreground
  readonly property color urgent: bar ? bar.urgent : Color.urgent
  readonly property color dim: Qt.darker(foreground, 1.55)
  readonly property color subtle: Qt.rgba(foreground.r, foreground.g, foreground.b, 0.07)
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family

  // The bar builds one copy of this widget per monitor; all share the one
  // service the shell creates from the manifest.
  readonly property var sharedService: root.bar && root.bar.shell
      && typeof root.bar.shell.serviceFor === "function"
      ? root.bar.shell.serviceFor(root.moduleName) : null
  readonly property var svc: sharedService || placeholder

  Binding {
    target: root.sharedService
    property: "settings"
    value: root.settings
    when: root.sharedService !== null
  }

  QtObject {
    id: placeholder
    property var windows: []
    property var liveBrowsers: []
    property var sessions: []
    property var helperErrors: []
    property bool loaded: false
    property bool refreshing: false
    property string busyAction: ""
    property string message: ""
    property bool messageIsError: false
    property double nowMs: Date.now()
    property int liveTabCount: 0
    property int browserWindowCount: 0
    property var lastAutosave: null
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

  // ----- panel state -----
  property string expandedSession: ""
  property string renamingSession: ""
  property string pendingConfirm: ""   // "<action>:<sessionId>[:<window>]"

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
    if (!root.bar || !root.bar.shell || typeof root.bar.shell.updateEntryInline !== "function") return
    var entry = { id: root.moduleName }
    for (var k in settings) if (k !== "id") entry[k] = settings[k]
    entry[key] = value
    root.bar.shell.updateEntryInline(root.moduleName, entry)
  }

  function browserTabTotal(key) {
    var n = 0, found = false
    var list = svc.liveBrowsers
    for (var i = 0; i < list.length; i++)
      if (list[i].key === key) { n += list[i].tabCount || 0; found = true }
    return found ? n : -1
  }

  readonly property int webAppCount: svc.windows.length - svc.browserWindowCount
  readonly property string summaryText: {
    var parts = [Model.plural(svc.browserWindowCount, "window")]
    if (svc.loaded) parts.push(Model.plural(svc.liveTabCount, "tab"))
    if (webAppCount > 0) parts.push(Model.plural(webAppCount, "web app"))
    return parts.join(" · ")
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  onOpenedChanged: {
    if (opened) {
      pendingConfirm = ""
      renamingSession = ""
      svc.refresh()
      Qt.callLater(function() { keyCatcher.forceActiveFocus() })
    }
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

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    onPressed: function(buttonCode) {
      if (buttonCode === Qt.MiddleButton) root.svc.saveNow("")
      else root.toggle()
    }

    iconComponent: Component {
      Item {
        Text {
          textFormat: Text.PlainText
          anchors.centerIn: parent
          text: "󰖟"
          color: root.svc.browserWindowCount > 0 ? button.foreground : Qt.darker(button.foreground, 1.55)
          font.family: root.fontFamily
          font.pixelSize: Style.bar.iconFont
        }
      }
    }

    tooltipText: "Browsers: " + root.summaryText + "\nMiddle-click to save a session"
  }

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: keyCatcher
    contentWidth: panel.fittedContentWidth(Style.space(460))
    contentHeight: panel.fittedContentHeight(column.implicitHeight, Style.space(900))

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }
      onTextKey: function(t) {
        if (t === "s" || t === "S") root.svc.saveNow("")
        else if (t === "r" || t === "R") root.svc.refresh()
      }

      Flickable {
        id: panelFlick
        anchors.fill: parent
        contentWidth: width
        contentHeight: column.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        flickableDirection: Flickable.VerticalFlick
        interactive: contentHeight > height
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

        Column {
          id: column
          width: panelFlick.width
          spacing: Style.space(12)

          // ---------- hero ----------
          PanelHero {
            id: hero
            width: parent.width
            title: "Browsers"
            meta: root.summaryText
            foreground: root.foreground
            fontFamily: root.fontFamily
            iconComponent: Component {
              Text {
                textFormat: Text.PlainText
                text: "󰖟"
                color: root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.display
              }
            }
            trailingControl: Component {
              Button {
                text: root.svc.busyAction === "save" ? "Saving…" : "Save session"
                iconText: "󰆓"
                iconSpinning: false
                foreground: root.foreground
                bordered: true
                tooltipText: "Save all open browser windows (S)"
                onClicked: root.svc.saveNow("")
              }
            }
          }

          // ---------- status ----------
          Text {
            textFormat: Text.PlainText
            visible: text !== ""
            width: parent.width
            text: root.svc.message !== "" ? root.svc.message
                : (root.svc.helperErrors.length ? "Could not read: " + root.svc.helperErrors.join("; ") : "")
            color: root.svc.messageIsError || root.svc.message === "" ? root.urgent : root.dim
            font.family: root.fontFamily
            font.pixelSize: Style.font.bodySmall
            wrapMode: Text.WordWrap
          }

          // ---------- open windows ----------
          Column {
            width: parent.width
            spacing: Style.space(6)

            PanelSeparator { foreground: root.foreground }
            PanelSectionHeader {
              text: "OPEN WINDOWS"
              foreground: root.foreground
              fontFamily: root.fontFamily
            }

            Text {
              textFormat: Text.PlainText
              visible: root.svc.windows.length === 0
              text: "No browser windows are open."
              color: root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.body
            }

            Repeater {
              model: root.svc.windows

              Column {
                id: winEntry
                required property var modelData
                required property int index
                readonly property bool firstOfGroup: index === 0 || root.svc.windows[index - 1].key !== modelData.key
                width: parent.width
                spacing: Style.space(4)

                Text {
                  textFormat: Text.PlainText
                  visible: winEntry.firstOfGroup
                  topPadding: winEntry.index === 0 ? 0 : Style.space(6)
                  text: {
                    if (winEntry.modelData.webApp) return winEntry.modelData.browserName.toUpperCase() + "  ·  not saved in sessions"
                    var total = root.browserTabTotal(winEntry.modelData.key)
                    return winEntry.modelData.glyph + "  " + winEntry.modelData.browserName.toUpperCase()
                        + (total >= 0 ? "  ·  " + Model.plural(total, "tab") : "")
                  }
                  color: root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  font.letterSpacing: 0.5
                }

                WindowRow {
                  width: parent.width
                  win: winEntry.modelData
                }
              }
            }
          }

          // ---------- saved sessions ----------
          Column {
            width: parent.width
            spacing: Style.space(6)

            PanelSeparator { foreground: root.foreground }
            PanelSectionHeader {
              text: "SAVED SESSIONS"
              foreground: root.foreground
              fontFamily: root.fontFamily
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
                width: parent.width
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
          }

          // ---------- autosave ----------
          Column {
            width: parent.width
            spacing: Style.space(8)

            PanelSeparator { foreground: root.foreground }
            PanelSectionHeader {
              text: "AUTOSAVE"
              foreground: root.foreground
              fontFamily: root.fontFamily
            }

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

  // ======================================================================

  component WindowRow: CursorSurface {
    id: row
    property var win: ({})
    readonly property real thumbW: Style.space(112)
    readonly property real thumbH: Style.space(66)
    foreground: root.foreground
    hasCursor: rowMouse.containsMouse
    implicitHeight: thumbH + Style.space(10)

    MouseArea {
      id: rowMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: {
        root.svc.focusWindow(row.win.address)
        root.close()
      }
    }

    Rectangle {
      id: thumb
      x: Style.space(6)
      anchors.verticalCenter: parent.verticalCenter
      width: row.thumbW
      height: row.thumbH
      radius: Style.cornerRadius
      color: root.subtle
      clip: true

      ScreencopyView {
        id: preview
        anchors.centerIn: parent
        width: implicitWidth
        height: implicitHeight
        // Capture only while the panel is open, so previews cost nothing
        // in the background.
        captureSource: root.opened && row.win.toplevel ? row.win.toplevel.wayland : null
        live: root.opened
        paintCursor: false
        constraintSize: Qt.size(row.thumbW, row.thumbH)
      }

      Text {
        textFormat: Text.PlainText
        anchors.centerIn: parent
        visible: !preview.hasContent
        text: row.win.glyph || "󰖟"
        color: root.dim
        font.family: root.fontFamily
        font.pixelSize: Style.font.display
      }
    }

    Column {
      anchors.left: thumb.right
      anchors.leftMargin: Style.space(10)
      anchors.right: parent.right
      anchors.rightMargin: Style.space(8)
      anchors.verticalCenter: parent.verticalCenter
      spacing: Style.space(3)

      Text {
        textFormat: Text.PlainText
        width: parent.width
        text: row.win.title || "(untitled)"
        color: root.foreground
        font.family: root.fontFamily
        font.pixelSize: Style.font.body
        wrapMode: Text.Wrap
        maximumLineCount: 2
        elide: Text.ElideRight
      }

      Text {
        textFormat: Text.PlainText
        width: parent.width
        text: {
          var parts = []
          if (row.win.webApp) parts.push(row.win.site)
          if (row.win.workspace !== "") parts.push("Workspace " + row.win.workspace)
          if (!row.win.webApp) {
            if (row.win.tabCount >= 0) parts.push(Model.plural(row.win.tabCount, "tab"))
            else parts.push(root.svc.loaded ? "? tabs" : "…")
          }
          return parts.join(" · ")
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
          onAccepted: { root.svc.renameSession(srow.sid, text); root.renamingSession = "" }
          onVisibleChanged: if (visible) { text = srow.session.name || ""; forceActiveFocus(); selectAll() }
        }
        Button {
          id: saveName
          iconText: "󰄬"
          tooltipText: "Save name"
          foreground: root.foreground
          onClicked: { root.svc.renameSession(srow.sid, nameField.text); root.renamingSession = "" }
        }
        Button {
          id: cancelName
          iconText: "󰅖"
          tooltipText: "Cancel"
          foreground: root.foreground
          onClicked: root.renamingSession = ""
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
          visible: (srow.session.windowCount || 0) > 1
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
        spacing: Style.space(4)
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
                text: wrow.modelData.browser + "  ·  " + Model.plural(wrow.modelData.tabCount, "tab")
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
              text: root.pendingConfirm === key ? "Open " + wrow.modelData.tabCount + "?" : "Restore"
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
