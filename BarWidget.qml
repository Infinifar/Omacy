import QtQuick
import qs.Commons as Commons
import qs.Ui as Ui
import "Control.js" as Control

Ui.BarWidget {
  id: root
  moduleName: "io.github.infinifar.omacy"
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  readonly property var barApi: bar
  readonly property var service: barApi && barApi.shell ? barApi.shell.serviceFor(moduleName) : null
  readonly property string status: service ? service.backendStatus : "unavailable"
  readonly property SettingsPanel panel: settingsPanel.item as SettingsPanel
  readonly property bool opened: panel?.opened === true
  readonly property bool popoutSwitchClosing: panel?.popoutSwitchClosing === true
  readonly property bool warning: !service || service.configIssue !== "" || service.stateError
      || status === "unavailable" || status === "unconfirmed"

  function open() { panel?.open() }
  function close() { panel?.close() }
  function toggle() { panel?.toggle() }
  function closeForPopoutSwitch() { panel?.closeForPopoutSwitch() }

  function injectPanel() {
    const target = root.panel
    if (!target) return
    target.bar = root.bar
    target.anchorItem = button
    target.hostWidget = root
    target.service = Qt.binding(() => root.service)
    target.strings = strings
  }
  onBarChanged: injectPanel()

  Loader {
    id: settingsPanel
    source: Qt.resolvedUrl("SettingsPanel.qml")
    visible: false
    onLoaded: {
      root.injectPanel()
      Qt.callLater(root.injectPanel)
    }
  }

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  Ui.WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: {
      if (root.warning) return "󰻍"
      if (root.status === "on") return "󰕥"
      if (root.status === "pending") return "󱆣"
      if (root.status === "empty") return "󰒙"
      return "󰦜"
    }
    active: root.warning
    dimmed: !root.warning && root.status === "off"
    pressable: !!root.service && root.service.configReady
    pressFeedbackButtons: Qt.LeftButton | Qt.RightButton
    activeFocusOnTab: pressable
    tooltipText: Control.tooltip([strings.t(root.service?.confirmedProtection ? "tooltip.on" : "tooltip.off")])
    onTooltipTextChanged: if (tooltipHovered && root.barApi) root.barApi.showTooltip(button, tooltipText)
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.LeftButton && button.pressable) root.service.toggleProtection()
      if (mouseButton === Qt.RightButton) root.toggle()
    }
    Keys.onSpacePressed: if (pressable) root.service.toggleProtection()
    Keys.onReturnPressed: if (pressable) root.service.toggleProtection()
    Keys.onEnterPressed: if (pressable) root.service.toggleProtection()
    Keys.onPressed: function(event) {
      if (pressable && (event.key === Qt.Key_Menu
          || (event.key === Qt.Key_F10 && (event.modifiers & Qt.ShiftModifier)))) {
        root.toggle()
        event.accepted = true
      }
    }
    Accessible.role: Accessible.CheckBox
    Accessible.name: strings.t("name")
    Accessible.description: tooltipText
    Accessible.checkable: true
    Accessible.checked: !!root.service && root.service.preferredEnabled
    Accessible.onToggleAction: if (pressable) root.service.toggleProtection()
  }
}
