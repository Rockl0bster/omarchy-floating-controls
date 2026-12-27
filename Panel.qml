import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Ui
import qs.Commons as Commons

Panel {
  id: root
  moduleName: "io.github.rockl0bster.floating-controls"
  ipcTarget: moduleName
  property string feedback: ""
  property bool installed: false
  property string selectedMode: "both"
  property string tileButton: "tile"
  property bool chromeTitlebar: false
  property bool dragSnap: false
  property bool topPicker: true
  property bool snapAssist: false
  property bool magneticSnap: false
  property bool defaultFloating: false
  readonly property color panelForeground: bar ? bar.foreground : Commons.Color.foreground
  readonly property string panelFontFamily: bar ? bar.fontFamily : Style.font.family
  readonly property string manager: decodeURIComponent(Qt.resolvedUrl("manage.py").toString().replace(/^file:\/\//, ""))

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  function run(action) {
    if (operation.running) return
    feedback = ""
    if (action === "install") {
      operation.command = [
        "python3", manager, action,
        "--mode", selectedMode,
        "--tile-button", tileButton,
        chromeTitlebar ? "--chrome-titlebar" : "--no-chrome-titlebar",
        dragSnap ? "--drag-snap" : "--no-drag-snap",
        topPicker ? "--top-picker" : "--no-top-picker",
        snapAssist ? "--snap-assist" : "--no-snap-assist",
        magneticSnap ? "--magnetic-snap" : "--no-magnetic-snap",
        defaultFloating ? "--default-floating" : "--no-default-floating"
      ]
    } else {
      operation.command = ["python3", manager, action]
    }
    operation.running = true
  }
  function refresh() {
    if (!status.running) status.running = true
  }
  Component.onCompleted: refresh()
  onOpenedChanged: if (opened) refresh()

  Process {
    id: status
    command: ["python3", root.manager, "status", "--json"]
    stdout: StdioCollector {
      onStreamFinished: {
        try {
          var state = JSON.parse(text)
          root.installed = state.installed === true
          root.selectedMode = state.mode || "both"
          root.tileButton = state.tile_button || "tile"
          root.chromeTitlebar = state.chrome_titlebar === true
          root.dragSnap = state.drag_snap === true
          root.topPicker = state.top_picker !== false
          root.snapAssist = state.snap_assist === true
          root.magneticSnap = state.magnetic_snap === true
          root.defaultFloating = state.default_floating === true
        } catch (error) { root.feedback = strings.t("failed") }
      }
    }
  }
  Process {
    id: operation
    property string output: ""
    stdout: StdioCollector { onStreamFinished: operation.output = text }
    stderr: StdioCollector { onStreamFinished: if (text.trim()) operation.output = text }
    onStarted: output = ""
    onExited: function(code) {
      root.feedback = code === 0 ? strings.t("done") : strings.t("failed") + " " + output.trim()
      root.refresh()
    }
  }

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: "󰖲"
    tooltipText: strings.t("title")
    onPressed: function(b) { root.toggle() }
  }
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: keys
    contentWidth: panel.fittedContentWidth(Style.space(360))
    contentHeight: panel.fittedContentHeight(Math.min(column.implicitHeight, Style.space(620)))
    PanelKeyCatcher {
      id: keys
      anchors.fill: parent
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }

      Flickable {
        id: scroller
        anchors.fill: parent
        contentWidth: width
        contentHeight: column.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds

        Column {
          id: column
          width: scroller.width
          spacing: Style.space(10)

          PanelSectionHeader { text: strings.t("title"); foreground: root.panelForeground; fontFamily: root.panelFontFamily }

          Text {
            width: parent.width
            textFormat: Text.PlainText
            wrapMode: Text.WordWrap
            color: root.panelForeground
            font.family: root.panelFontFamily
            font.pixelSize: Style.font.bodySmall
            text: root.installed ? strings.t("active") : strings.t("inactive")
          }

          Image {
            anchors.horizontalCenter: parent.horizontalCenter
            width: Math.min(parent.width, implicitWidth)
            height: 33
            fillMode: Image.PreserveAspectFit
            asynchronous: false
            source: Qt.resolvedUrl("previews/" + (root.selectedMode === "workspace" ? "workspace"
              : root.selectedMode === "halves" ? "halves" : root.selectedMode === "none" ? "none" : "both") + ".png")
          }

          GridLayout {
            width: parent.width
            columns: 2
            columnSpacing: Style.space(6)
            rowSpacing: Style.space(6)
            Button {
              Layout.fillWidth: true
              text: strings.t("mode_both")
              selected: root.selectedMode === "both"
              foreground: root.panelForeground
              enabled: !operation.running
              onClicked: root.selectedMode = "both"
            }
            Button {
              Layout.fillWidth: true
              text: strings.t("mode_workspace")
              selected: root.selectedMode === "workspace"
              foreground: root.panelForeground
              enabled: !operation.running
              onClicked: root.selectedMode = "workspace"
            }
            Button {
              Layout.fillWidth: true
              text: strings.t("mode_halves")
              selected: root.selectedMode === "halves"
              foreground: root.panelForeground
              enabled: !operation.running
              onClicked: root.selectedMode = "halves"
            }
            Button {
              Layout.fillWidth: true
              text: strings.t("mode_none")
              selected: root.selectedMode === "none"
              foreground: root.panelForeground
              enabled: !operation.running
              onClicked: root.selectedMode = "none"
            }
          }

          RowLayout {
            width: parent.width
            spacing: Style.space(6)
            Text {
              Layout.alignment: Qt.AlignVCenter
              textFormat: Text.PlainText
              color: root.panelForeground
              font.family: root.panelFontFamily
              font.pixelSize: Style.font.bodySmall
              font.bold: true
              text: strings.t("tile_button_label")
            }
            // Matches Omarchy's native titlebar "tile" vector shape (left pane + two stacked right panes).
            Item {
              id: tileButtonGlyph
              readonly property int sz: Math.max(12, Math.round(Style.font.bodySmall * 0.95))
              Layout.alignment: Qt.AlignVCenter
              Layout.preferredWidth: sz
              Layout.preferredHeight: sz
              implicitWidth: sz
              implicitHeight: sz
              Rectangle {
                anchors.fill: parent
                color: "transparent"
                border.width: 1.5
                border.color: root.panelForeground
              }
              Rectangle {
                x: Math.round(parent.width / 2) - 1
                y: 0
                width: 1.5
                height: parent.height
                color: root.panelForeground
              }
              Rectangle {
                x: Math.round(parent.width / 2)
                y: Math.round(parent.height / 2) - 1
                width: parent.width - x
                height: 1.5
                color: root.panelForeground
              }
            }
            Item { Layout.fillWidth: true }
          }

          RowLayout {
            width: parent.width
            spacing: Style.space(6)
            Button {
              Layout.fillWidth: true
              text: strings.t("tile_button_tile")
              selected: root.tileButton === "tile"
              foreground: root.panelForeground
              enabled: !operation.running
              onClicked: root.tileButton = "tile"
            }
            Button {
              Layout.fillWidth: true
              text: strings.t("tile_button_picker")
              selected: root.tileButton === "picker"
              foreground: root.panelForeground
              enabled: !operation.running
              onClicked: root.tileButton = "picker"
            }
            Button {
              Layout.fillWidth: true
              text: strings.t("tile_button_hide")
              selected: root.tileButton === "hide"
              foreground: root.panelForeground
              enabled: !operation.running
              onClicked: root.tileButton = "hide"
            }
          }

          Toggle {
            width: parent.width
            label: strings.t("drag_snap")
            description: strings.t("drag_snap_description")
            checked: root.dragSnap
            foreground: root.panelForeground
            fontFamily: root.panelFontFamily
            enabled: !status.running && !operation.running
            onClicked: root.dragSnap = !root.dragSnap
          }

          Toggle {
            width: parent.width
            visible: root.dragSnap
            label: strings.t("top_picker")
            description: strings.t("top_picker_description")
            checked: root.topPicker
            foreground: root.panelForeground
            fontFamily: root.panelFontFamily
            enabled: !status.running && !operation.running
            onClicked: root.topPicker = !root.topPicker
          }

          Toggle {
            width: parent.width
            label: strings.t("snap_assist")
            description: strings.t("snap_assist_description")
            checked: root.snapAssist
            foreground: root.panelForeground
            fontFamily: root.panelFontFamily
            enabled: !status.running && !operation.running
            onClicked: root.snapAssist = !root.snapAssist
          }

          Toggle {
            width: parent.width
            label: strings.t("magnetic_snap")
            description: strings.t("magnetic_snap_description")
            checked: root.magneticSnap
            foreground: root.panelForeground
            fontFamily: root.panelFontFamily
            enabled: !status.running && !operation.running
            onClicked: root.magneticSnap = !root.magneticSnap
          }

          Toggle {
            width: parent.width
            label: strings.t("chrome_titlebar")
            description: strings.t("chrome_titlebar_description")
            checked: root.chromeTitlebar
            foreground: root.panelForeground
            fontFamily: root.panelFontFamily
            enabled: !status.running && !operation.running
            onClicked: root.chromeTitlebar = !root.chromeTitlebar
          }

          Toggle {
            width: parent.width
            label: strings.t("default_floating")
            description: strings.t("default_floating_description")
            checked: root.defaultFloating
            foreground: root.panelForeground
            fontFamily: root.panelFontFamily
            enabled: !status.running && !operation.running
            onClicked: root.defaultFloating = !root.defaultFloating
          }

          Button {
            width: parent.width
            text: root.installed ? strings.t("apply") : strings.t("install")
            foreground: root.panelForeground
            enabled: !status.running && !operation.running
            onClicked: root.run("install")
          }

          Button {
            width: parent.width
            visible: root.installed
            text: strings.t("remove")
            foreground: root.panelForeground
            enabled: !operation.running
            onClicked: root.run("uninstall")
          }

          Text {
            width: parent.width
            visible: root.feedback !== ""
            textFormat: Text.PlainText
            wrapMode: Text.WordWrap
            color: root.panelForeground
            font.family: root.panelFontFamily
            text: root.feedback
          }
        }
      }
    }
  }
}
