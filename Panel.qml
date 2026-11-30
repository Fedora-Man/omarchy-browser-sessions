import QtQuick
import qs.Commons
import qs.Ui
import "Model.js" as Model

// Bar icon. Clicking opens the Browser Sessions window (the plugin's overlay
// entry point); middle-click saves a session.
BarWidget {
  id: root

  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family

  // The bar builds one copy of this widget per monitor; all share the one
  // service the shell creates from the manifest.
  readonly property var sharedService: root.bar && root.bar.shell
      && typeof root.bar.shell.serviceFor === "function"
      ? root.bar.shell.serviceFor(root.moduleName) : null

  // Feed this entry's shell.json settings to the shared service.
  Binding {
    target: root.sharedService
    property: "settings"
    value: root.settings
    when: root.sharedService !== null
  }

  readonly property int windowCount: sharedService ? sharedService.browserWindowCount : 0
  readonly property string summaryText: {
    if (!sharedService) return ""
    var parts = [Model.plural(sharedService.browserWindowCount, "window")]
    if (sharedService.loaded) parts.push(Model.plural(sharedService.liveTabCount, "tab"))
    return parts.join(" · ")
  }

  function toggleWindow() {
    if (root.bar && root.bar.shell && typeof root.bar.shell.toggle === "function")
      root.bar.shell.toggle(root.moduleName, "")
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    onPressed: function(buttonCode) {
      if (buttonCode === Qt.MiddleButton) {
        if (root.sharedService) root.sharedService.saveNow("")
      } else {
        root.toggleWindow()
      }
    }

    iconComponent: Component {
      Item {
        Text {
          textFormat: Text.PlainText
          anchors.centerIn: parent
          text: "󰖟"
          color: root.windowCount > 0 ? button.foreground : Qt.darker(button.foreground, 1.55)
          font.family: root.fontFamily
          font.pixelSize: Style.bar.iconFont
        }
      }
    }

    tooltipText: "Browsers: " + root.summaryText + "\nClick to open · middle-click to save a session"
  }
}
