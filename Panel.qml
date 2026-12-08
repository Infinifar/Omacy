pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls as Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Hyprland
import qs.Commons as Commons
import qs.Ui as Ui
import "Control.js" as Control

Ui.Panel {
  id: root
  moduleName: "io.github.infinifar.omacy"
  manageIpc: false

  property var shell: null
  property var service: null
  property Item settingsAnchor: null
  property var settingsScreen: null
  property var draft: []
  property var baselineClasses: []
  property bool showAllApps: false
  property string revision: ""
  property string saveStatus: ""
  property string pendingClass: ""
  property bool waiting: false

  readonly property bool ready: service?.configReady === true
  readonly property bool saving: service?.savingConfig === true
  readonly property bool changedElsewhere: ready && revision !== service.configRevision
  readonly property bool dirty: JSON.stringify(draft) !== JSON.stringify(baselineClasses)
  readonly property var available: opened ? Control.openClasses(Hyprland.toplevels.values, draft) : []
  readonly property var appPreview: Control.protectedAppPreview(draft, showAllApps)
  readonly property string protectionStatus: service?.backendStatus ?? "unavailable"
  readonly property var popoutColors: Commons.Color.popups
  readonly property var spacing: Commons.Style.spacing
  readonly property var fontStyle: Commons.Style.font
  readonly property color foreground: popoutColors.text

  function appIcon(appClass) {
    const entry = DesktopEntries.byId(appClass)
      ?? DesktopEntries.applications.values.find(candidate => candidate.startupClass === appClass)
    const icon = entry?.icon ?? ""
    if (icon.startsWith("/")) return "file://" + icon.split("/").map(encodeURIComponent).join("/")
    return /^[\w.-]+$/.test(icon) ? Quickshell.iconPath(icon, true) : ""
  }

  function reloadDraft() {
    if (!root.ready) return
    root.baselineClasses = root.service.classes.slice()
    root.draft = root.baselineClasses.slice()
    root.revision = root.service.configRevision
    root.saveStatus = ""
    root.pendingClass = ""
  }

  function open(payload) {
    if (root.opened) return
    const origin = payload === '{"source":"bar"}' ? root.service?.settingsOrigin : null
    root.settingsAnchor = origin?.anchor ?? null
    root.bar = root.settingsAnchor ? origin.bar : null
    if (root.service) root.service.settingsOrigin = null
    const screenName = Hyprland.focusedMonitor?.name
    root.settingsScreen = Quickshell.screens.find(screen => screen.name === screenName) ?? null
    root.showAllApps = false
    root.reloadDraft()
    root.controller.show()
  }

  function close() {
    if (!root.opened) return
    root.controller.hide()
    Qt.callLater(() => {
      if (!root.opened) root.shell?.hide(root.moduleName)
    })
  }

  function addClass(value) {
    if (root.saving || root.draft.includes(value)) return false
    const next = Control.readClasses(root.draft.concat([value]))
    if (next === null) return false
    root.draft = next
    root.saveStatus = ""
    return true
  }

  function save() {
    if (!root.ready || !root.dirty || root.saving || root.changedElsewhere || !root.revision) return
    root.waiting = true
    const result = root.service.saveConfig(root.draft, root.revision)
    if (result) {
      root.waiting = false
      root.saveStatus = result
    }
  }

  Connections {
    target: root.service
    function onConfigReadyChanged() {
      if (root.opened && !root.dirty) root.reloadDraft()
    }
    function onConfigRevisionChanged() {
      if (root.opened && !root.dirty && !root.pendingClass && !root.waiting) root.reloadDraft()
    }
    function onConfigSaveFinished(result) {
      if (!root.waiting) return
      root.waiting = false
      if (!root.opened) return
      if (result === "saved") root.reloadDraft()
      root.saveStatus = result
    }
  }

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  Ui.KeyboardPanel {
    id: panel
    anchorItem: root.settingsAnchor
    bar: root.bar
    screen: anchorWindow?.screen ?? root.settingsScreen
    owner: root
    open: root.opened
    focusTarget: panel.loadedContent
    contentWidth: panel.fittedContentWidth(Commons.Style.space(430))
    contentHeight: panel.fittedContentHeight(panel.loadedContent ? panel.loadedContentHeight : Commons.Style.space(240))

    content: FocusScope {
      id: form
      implicitHeight: fields.implicitHeight
      focus: true
      LayoutMirroring.enabled: Commons.I18n.rightToLeft
      LayoutMirroring.childrenInherit: true

      Keys.onEscapePressed: root.close()
      ColumnLayout {
        id: fields
        anchors.fill: parent
        spacing: root.spacing.md

        RowLayout {
          Layout.fillWidth: true
          spacing: root.spacing.md

          Text {
            Layout.fillWidth: true
            text: strings.t("settings.title")
            textFormat: Text.PlainText
            wrapMode: Text.WordWrap
            color: root.foreground
            font.family: root.fontStyle.family
            font.pixelSize: root.fontStyle.subtitle
            font.bold: true
          }
          Text {
            Layout.maximumWidth: fields.width / 2
            visible: text !== ""
            text: root.protectionStatus === "on" || root.protectionStatus === "off"
              ? strings.t("status." + root.protectionStatus) : ""
            textFormat: Text.PlainText
            wrapMode: Text.WordWrap
            color: root.foreground
            opacity: 0.78
            font.family: root.fontStyle.family
            font.pixelSize: root.fontStyle.bodySmall
          }
        }

        Text {
          Layout.fillWidth: true
          visible: root.draft.length === 0
          text: strings.t("settings.empty")
          textFormat: Text.PlainText
          wrapMode: Text.WordWrap
          color: root.foreground
          font.family: root.fontStyle.family
          font.pixelSize: root.fontStyle.body
        }

        ListView {
          id: appList
          Layout.fillWidth: true
          Layout.fillHeight: true
          Layout.minimumHeight: 0
          Layout.preferredHeight: Math.min(count * rowHeight + Math.max(0, count - 1) * spacing, Commons.Style.space(180))
          visible: count > 0
          model: root.appPreview.items
          clip: true
          spacing: root.spacing.xs
          boundsBehavior: Flickable.StopAtBounds
          readonly property real rowHeight: Math.max(root.spacing.controlHeight, Commons.Style.space(30))
          Controls.ScrollBar.vertical: Controls.ScrollBar {}

          delegate: RowLayout {
            id: entry
            required property string modelData
            required property int index
            width: appList.width - Commons.Style.space(12)
            height: appList.rowHeight
            spacing: root.spacing.md

            Item {
              Layout.preferredWidth: Commons.Style.space(22)
              Layout.preferredHeight: Layout.preferredWidth

              Image {
                id: icon
                anchors.fill: parent
                source: root.appIcon(entry.modelData)
                sourceSize: Qt.size(width * 2, height * 2)
                fillMode: Image.PreserveAspectFit
                asynchronous: true
                visible: status === Image.Ready
              }
              Text {
                anchors.centerIn: parent
                visible: !icon.visible
                text: "󰀻"
                textFormat: Text.PlainText
                color: root.foreground
                font.family: root.fontStyle.family
                font.pixelSize: root.fontStyle.icon
              }
            }

            Text {
              Layout.fillWidth: true
              text: entry.modelData
              textFormat: Text.PlainText
              elide: Text.ElideRight
              color: root.foreground
              font.family: root.fontStyle.family
              font.pixelSize: root.fontStyle.body
            }
            Ui.PanelActionButton {
              iconText: "󰅖"
              foreground: root.foreground
              hoverColor: Commons.Color.urgent
              focusable: true
              enabled: !root.saving
              Accessible.name: strings.t("settings.remove").arg(entry.modelData)
              onActiveFocusChanged: if (activeFocus) appList.positionViewAtIndex(entry.index, ListView.Contain)
              onClicked: {
                if (activeFocus) manual.forceActiveFocus()
                root.draft = root.draft.filter(value => value !== entry.modelData)
                root.saveStatus = ""
              }
            }
          }
        }

        Ui.Button {
          Layout.alignment: Qt.AlignLeft
          visible: root.appPreview.remaining > 0
          text: root.showAllApps ? strings.t("settings.collapseApps")
            : strings.tn("settings.expandApps", root.appPreview.remaining)
                .arg(Commons.I18n.formatNumber(root.appPreview.remaining))
          iconText: root.showAllApps ? "󰅃" : "󰅀"
          foreground: root.foreground
          focusable: true
          onClicked: {
            root.showAllApps = !root.showAllApps
            if (!root.showAllApps) appList.positionViewAtBeginning()
          }
        }

        Ui.Dropdown {
          id: chooser
          Layout.fillWidth: true
          enabled: root.ready && root.available.length > 0 && !root.saving
          showLabel: false
          value: ""
          options: [{ value: "", label: strings.t(root.available.length ? "settings.openApps" : "settings.noOpenApps") }]
            .concat(root.available)
          onChanged: function(value) {
            chooser.value = ""
            if (value && !root.addClass(value)) root.saveStatus = "invalid"
          }
        }

        RowLayout {
          Layout.fillWidth: true
          spacing: root.spacing.sm

          Ui.TextField {
            id: manual
            Layout.fillWidth: true
            foreground: root.foreground
            enabled: root.ready && !root.saving
            maximumLength: 256
            text: root.pendingClass
            placeholderText: strings.t("settings.classPlaceholder")
            Accessible.name: placeholderText
            focus: true
            onTextEdited: root.pendingClass = text
            onAccepted: if (root.addClass(text)) root.pendingClass = ""
          }

          Ui.Button {
            text: strings.t("settings.add")
            foreground: root.foreground
            focusable: true
            bordered: true
            enabled: !root.saving && !!manual.text && !root.draft.includes(manual.text)
                && Control.readClasses(root.draft.concat([manual.text])) !== null
            onClicked: if (root.addClass(manual.text)) root.pendingClass = ""
          }
        }

        Text {
          Layout.fillWidth: true
          visible: text !== ""
          text: {
            if (root.saving) return strings.t("settings.saving")
            if (root.changedElsewhere || root.saveStatus === "conflict") return strings.t("settings.conflict")
            if (root.service?.configIssue) return strings.t("config." + root.service.configIssue)
            if (root.saveStatus && root.saveStatus !== "saved") return strings.t("settings." + root.saveStatus)
            if (root.service?.stateError) return strings.t("state.error")
            const status = root.protectionStatus
            const detail = status === "on" || status === "off" || (status === "empty" && root.draft.length === 0)
              ? "" : strings.t("status." + status)
            if (root.saveStatus !== "saved") return detail
            return detail ? strings.t("settings.saved") + "\n" + detail : strings.t("settings.saved")
          }
          textFormat: Text.PlainText
          wrapMode: Text.WordWrap
          color: root.foreground
          font.family: root.fontStyle.family
          font.pixelSize: root.fontStyle.bodySmall
        }

        RowLayout {
          Layout.alignment: Qt.AlignRight
          spacing: root.spacing.sm
          Ui.Button {
            visible: root.changedElsewhere || root.saveStatus === "conflict"
            enabled: !root.saving
            text: strings.t("settings.reload")
            foreground: root.foreground
            focusable: true
            onClicked: root.reloadDraft()
          }
          Ui.Button {
            text: strings.t(root.dirty || root.pendingClass ? "settings.cancel" : "settings.close")
            foreground: root.foreground
            focusable: true
            onClicked: root.close()
          }
          Ui.Button {
            text: strings.t("settings.save")
            foreground: root.foreground
            bordered: true
            selected: enabled
            focusable: true
            enabled: root.dirty && !root.saving && !root.changedElsewhere && root.revision !== ""
            onClicked: root.save()
          }
        }
      }
    }
  }
}
