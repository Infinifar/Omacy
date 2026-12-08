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
  readonly property bool warning: !service || service.configIssue !== "" || service.stateError
      || status === "unavailable" || status === "unconfirmed"

  function toggleSettings(usePointer) {
    const shell = barApi?.shell
    if (!shell) return
    if (shell.isPluginOpen(moduleName)) {
      if (service) service.settingsOrigin = null
      shell.hide(moduleName)
      return
    }

    const position = usePointer && pointer.hovered
      ? pointer.point.position : Qt.point(button.width / 2, button.height / 2)
    clickAnchor.x = position.x
    clickAnchor.y = position.y
    if (service) service.settingsOrigin = { anchor: clickAnchor, bar: barApi }
    if (!shell.summon(moduleName, '{"source":"bar"}') && service) service.settingsOrigin = null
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
      if (mouseButton === Qt.RightButton) root.toggleSettings(true)
    }
    Keys.onSpacePressed: if (pressable) root.service.toggleProtection()
    Keys.onReturnPressed: if (pressable) root.service.toggleProtection()
    Keys.onEnterPressed: if (pressable) root.service.toggleProtection()
    Keys.onPressed: function(event) {
      if (pressable && (event.key === Qt.Key_Menu
          || (event.key === Qt.Key_F10 && (event.modifiers & Qt.ShiftModifier)))) {
        root.toggleSettings(false)
        event.accepted = true
      }
    }
    Accessible.role: Accessible.CheckBox
    Accessible.name: strings.t("name")
    Accessible.description: tooltipText
    Accessible.checkable: true
    Accessible.checked: !!root.service && root.service.preferredEnabled
    Accessible.onToggleAction: if (pressable) root.service.toggleProtection()

    HoverHandler {
      id: pointer
    }

    Item {
      id: clickAnchor
    }
  }
}
