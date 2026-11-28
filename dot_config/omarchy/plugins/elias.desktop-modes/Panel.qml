import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import qs.Commons
import qs.Ui

Panel {
  id: root
  moduleName: "elias.desktop-modes"
  ipcTarget: "elias.desktop-modes"
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  readonly property string script: (Quickshell.env("XDG_CONFIG_HOME") || Quickshell.env("HOME") + "/.config") + "/hypr/desktop-modes.sh"
  readonly property var workspaces: ["series", "split", "independent", "linked", "global"]
  readonly property var layouts: ["original", "tile-tile", "tile-scroll", "scroll-tile", "scroll-scroll", "tile-float"]
  property string workspaceMode: ""
  property string layoutMode: "original"
  property bool failed: false
  property int section: 0
  property int cursor: 0

  function apply(action, mode) {
    if (change.running) return
    failed = false
    change.command = ["bash", script, action, mode || ""]
    change.running = true
  }

  function setStatus(output) {
    const fields = output.trim().split(/\s+/)
    if (fields.length === 3 && workspaces.includes(fields[2]) && layouts.includes(fields[1])) {
      workspaceMode = fields[2]
      layoutMode = fields[1]
    }
  }

  function choiceCount() {
    return section === 0 ? workspaces.length : layouts.length
  }

  onOpenedChanged: if (opened) {
    section = 0
    cursor = Math.max(0, workspaces.indexOf(workspaceMode))
    refresh.running = true
  }
  Component.onCompleted: refresh.running = true

  Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  Process {
    id: refresh
    command: ["bash", root.script, "status"]
    stdout: StdioCollector { onStreamFinished: root.setStatus(text) }
  }

  Process {
    id: change
    stdout: StdioCollector { onStreamFinished: root.setStatus(text) }
    onExited: function(code, status) {
      root.failed = code !== 0 || status !== 0
      refresh.running = true
    }
  }

  Connections {
    target: Hyprland
    function onRawEvent(event) {
      if (event.name === "configreloaded" && !change.running) refresh.running = true
    }
  }

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: "󰍹"
    tooltipText: root.workspaceMode
      ? strings.t("summary").arg(strings.t(root.workspaceMode)).arg(strings.t(root.layoutMode))
      : strings.t("title")
    onPressed: function() { root.toggle() }
  }

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: keys
    contentWidth: panel.fittedContentWidth(Style.space(440))
    contentHeight: panel.fittedContentHeight(content.implicitHeight, Style.space(390))

    PanelKeyCatcher {
      id: keys
      anchors.fill: parent
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }
      onMoveRequested: function(dx, dy) {
        if (dx !== 0) {
          const restoreSelected = root.cursor === root.choiceCount()
          root.section = dx > 0 ? 1 : 0
          root.cursor = restoreSelected ? root.choiceCount() : Math.min(root.cursor, root.choiceCount() - 1)
        }
        if (dy !== 0) root.cursor = Math.max(0, Math.min(root.choiceCount(), root.cursor + dy))
      }
      onActivateRequested: {
        if (root.cursor === root.choiceCount()) root.apply("restore")
        else if (root.section === 0) root.apply("workspace", root.workspaces[root.cursor])
        else root.apply("layout", root.layouts[root.cursor])
      }

      Column {
        id: content
        width: parent.width
        spacing: Style.space(8)

        Text {
          text: strings.t("title")
          textFormat: Text.PlainText
          color: root.barForeground
          font.family: Style.font.family
          font.pixelSize: Style.font.title
          font.bold: true
        }

        Row {
          width: parent.width
          spacing: Style.space(8)
          ModeList {
            width: (parent.width - parent.spacing) / 2
            title: strings.t("workspaces")
            choices: root.workspaces
            activeMode: root.workspaceMode
            groupIndex: 0
            action: "workspace"
          }
          ModeList {
            width: (parent.width - parent.spacing) / 2
            title: strings.t("layouts")
            choices: root.layouts
            activeMode: root.layoutMode
            groupIndex: 1
            action: "layout"
          }
        }

        Button {
          width: parent.width
          text: strings.t("restore")
          hasCursor: root.cursor === root.choiceCount()
          enabled: !change.running
          onHovered: function(hovered) { if (hovered) root.cursor = root.choiceCount() }
          onClicked: root.apply("restore")
        }

        Text {
          width: parent.width
          visible: root.failed || change.running
          text: root.failed ? strings.t("error") : strings.t("working")
          textFormat: Text.PlainText
          wrapMode: Text.WordWrap
          color: root.barForeground
          font.family: Style.font.family
          font.pixelSize: Style.font.bodySmall
        }
      }
    }
  }

  component ModeList: Column {
    id: list
    required property string title
    required property var choices
    required property string activeMode
    required property int groupIndex
    required property string action

    Text {
      width: parent.width
      text: list.title
      textFormat: Text.PlainText
      elide: Text.ElideRight
      color: root.barForeground
      font.family: Style.font.family
      font.pixelSize: Style.font.bodySmall
    }
    Repeater {
      model: list.choices
      Button {
        required property string modelData
        required property int index
        width: list.width
        leftAlign: true
        text: strings.t(modelData)
        selected: modelData === list.activeMode
        hasCursor: root.section === list.groupIndex && root.cursor === index
        enabled: !change.running
        onHovered: function(hovered) {
          if (hovered) {
            root.section = list.groupIndex
            root.cursor = index
          }
        }
        onClicked: root.apply(list.action, modelData)
      }
    }
  }
}
