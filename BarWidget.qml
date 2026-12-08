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
    pressFeedbackButtons: Qt.LeftButton
    activeFocusOnTab: pressable
    tooltipText: {
      const service = root.service
      let statusLine
      if (root.status === "on" && service) {
        const count = service.classes.length
        statusLine = strings.tn("status.on", count).arg(Commons.I18n.formatNumber(count))
      } else {
        statusLine = strings.t("status." + root.status)
      }
      return Control.tooltip([
        statusLine,
        service && service.configIssue ? strings.t("config." + service.configIssue) : "",
        service && service.stateError ? strings.t("state.error") : "",
        button.pressable ? strings.t(service.preferredEnabled ? "action.off" : "action.on") : ""
      ])
    }
    onTooltipTextChanged: if (tooltipHovered && root.barApi) root.barApi.showTooltip(button, tooltipText)
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.LeftButton && button.pressable) root.service.toggleProtection()
    }
    Keys.onSpacePressed: if (pressable) root.service.toggleProtection()
    Keys.onReturnPressed: if (pressable) root.service.toggleProtection()
    Keys.onEnterPressed: if (pressable) root.service.toggleProtection()
    Accessible.role: Accessible.CheckBox
    Accessible.name: strings.t("name")
    Accessible.description: tooltipText
    Accessible.checkable: true
    Accessible.checked: !!root.service && root.service.preferredEnabled
    Accessible.onToggleAction: if (pressable) root.service.toggleProtection()
  }
}
