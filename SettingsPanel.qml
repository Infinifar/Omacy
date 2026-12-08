pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls as Controls
import QtQuick.Layouts
import Quickshell.Hyprland
import qs.Commons as Commons
import qs.Ui as Ui
import "Control.js" as Control

Ui.Panel {
  id: root
  moduleName: "io.github.infinifar.omacy"
  manageIpc: false

  property Item anchorItem: null
  property Item hostWidget: null
  property var service: null
  property var strings: null
  property var draft: []
  property var baselineClasses: []
  property string revision: ""
  property string saveStatus: ""
  property string pendingClass: ""
  property bool waiting: false

  readonly property bool ready: service?.configReady === true
  readonly property bool saving: service?.savingConfig === true
  readonly property bool changedElsewhere: ready && revision !== service.configRevision
  readonly property bool dirty: JSON.stringify(draft) !== JSON.stringify(baselineClasses)
  readonly property var available: opened ? Control.openClasses(Hyprland.toplevels.values, draft) : []
  readonly property var popoutColors: Commons.Color.popups
  readonly property var spacing: Commons.Style.spacing
  readonly property var fontStyle: Commons.Style.font
  readonly property var barApi: bar
  readonly property color foreground: popoutColors.text

  function reloadDraft() {
    if (!root.ready) return
    root.baselineClasses = root.service.classes.slice()
    root.draft = root.baselineClasses.slice()
    root.revision = root.service.configRevision
    root.saveStatus = ""
    root.pendingClass = ""
  }

  function open() {
    if (root.opened || !root.ready || !root.bar || !root.strings) return
    root.reloadDraft()
    root.controller.show()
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

  Ui.KeyboardPanel {
    id: panel
    anchorItem: root.anchorItem
    bar: root.bar
    owner: root.hostWidget || root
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
      Keys.onPressed: function(event) {
        if ((event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab)
            && (event.modifiers & Qt.ControlModifier)) {
          root.barApi?.switchPanelFrom(root.hostWidget || root,
                                   event.key === Qt.Key_Backtab || (event.modifiers & Qt.ShiftModifier) ? -1 : 1)
          event.accepted = true
        }
      }

      ColumnLayout {
        id: fields
        anchors.fill: parent
        spacing: root.spacing.md

        Text {
          Layout.fillWidth: true
          text: root.strings.t("settings.title")
          textFormat: Text.PlainText
          wrapMode: Text.WordWrap
          color: root.foreground
          font.family: root.fontStyle.family
          font.pixelSize: root.fontStyle.subtitle
          font.bold: true
        }

        Ui.Dropdown {
          id: chooser
          Layout.fillWidth: true
          enabled: root.available.length > 0 && !root.saving
          showLabel: false
          value: ""
          options: [{ value: "", label: root.strings.t(root.available.length ? "settings.openApps" : "settings.noOpenApps") }]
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
            enabled: !root.saving
            maximumLength: 256
            text: root.pendingClass
            placeholderText: root.strings.t("settings.classPlaceholder")
            Accessible.name: placeholderText
            focus: true
            onTextEdited: root.pendingClass = text
            onAccepted: if (root.addClass(text)) root.pendingClass = ""
          }

          Ui.Button {
            text: root.strings.t("settings.add")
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
          visible: root.draft.length === 0
          text: root.strings.t("settings.empty")
          textFormat: Text.PlainText
          wrapMode: Text.WordWrap
          color: root.foreground
          font.family: root.fontStyle.family
          font.pixelSize: root.fontStyle.body
        }

        ListView {
          id: selected
          Layout.fillWidth: true
          Layout.fillHeight: true
          Layout.minimumHeight: 0
          Layout.preferredHeight: Math.min(contentHeight, Commons.Style.space(154))
          visible: root.draft.length > 0
          model: root.draft
          clip: true
          spacing: root.spacing.sm
          boundsBehavior: Flickable.StopAtBounds
          Controls.ScrollBar.vertical: Controls.ScrollBar {}

          delegate: RowLayout {
            id: entry
            required property string modelData
            width: selected.width - Commons.Style.space(12)
            spacing: root.spacing.md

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
              Accessible.name: root.strings.t("settings.remove").arg(entry.modelData)
              onActiveFocusChanged: if (activeFocus) selected.positionViewAtIndex(root.draft.indexOf(entry.modelData), ListView.Contain)
              onClicked: {
                if (activeFocus) manual.forceActiveFocus()
                root.draft = root.draft.filter(value => value !== entry.modelData)
                root.saveStatus = ""
              }
            }
          }
        }

        Text {
          Layout.fillWidth: true
          visible: text !== ""
          text: {
            if (root.saving) return root.strings.t("settings.saving")
            if (root.changedElsewhere || root.saveStatus === "conflict") return root.strings.t("settings.conflict")
            if (root.service?.configIssue) return root.strings.t("config." + root.service.configIssue)
            if (root.saveStatus && root.saveStatus !== "saved") return root.strings.t("settings." + root.saveStatus)
            if (root.service?.stateError) return root.strings.t("state.error")
            const status = root.service?.backendStatus ?? "unavailable"
            const detail = status === "on"
              ? root.strings.tn("status.on", root.service.classes.length).arg(Commons.I18n.formatNumber(root.service.classes.length))
              : root.strings.t("status." + status)
            return root.saveStatus === "saved" ? root.strings.t("settings.saved") + "\n" + detail : detail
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
            text: root.strings.t("settings.reload")
            foreground: root.foreground
            focusable: true
            onClicked: root.reloadDraft()
          }
          Ui.Button {
            text: root.strings.t(root.dirty || root.pendingClass ? "settings.cancel" : "settings.close")
            foreground: root.foreground
            focusable: true
            onClicked: root.close()
          }
          Ui.Button {
            text: root.strings.t("settings.save")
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
