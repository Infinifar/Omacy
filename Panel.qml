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
  property bool draftRevealDuringIme: false
  property bool baselineRevealDuringIme: false
  property string draftPrivacyEffect: "theme"
  property string baselinePrivacyEffect: "theme"
  property var baselineOptions: Control.readOptions()
  property int draftBlurStrength: 72
  property var ignoredLayers: []
  property var ignoredApps: []
  property string pendingException: ""
  property bool draftRevealDuringComposition: false
  property bool showAllApps: false
  property bool showAllExceptions: false
  property string revision: ""
  property string saveStatus: ""
  property string pendingClass: ""
  property bool waiting: false

  readonly property bool ready: service?.configReady === true
  readonly property bool saving: service?.savingConfig === true
  readonly property bool changedElsewhere: ready && revision !== service.configRevision
  readonly property bool dirty: draftRevealDuringIme !== baselineRevealDuringIme
    || draftPrivacyEffect !== baselinePrivacyEffect
    || JSON.stringify(draftOptions) !== JSON.stringify(baselineOptions)
    || JSON.stringify(draft) !== JSON.stringify(baselineClasses)
  readonly property var draftOptions: ({ blurStrength: draftBlurStrength, ignoredLayers: ignoredLayers, ignoredApps: ignoredApps,
                                         revealDuringComposition: draftRevealDuringComposition })
  readonly property var available: opened ? Control.openClasses(Hyprland.toplevels.values, draft) : []
  readonly property var appPreview: Control.protectedAppPreview(draft, showAllApps)
  readonly property var exceptionPreview: Control.protectedAppPreview(
    ignoredApps.map(name => ({ kind: "app", name: name })).concat(ignoredLayers.map(name => ({ kind: "layer", name: name }))), showAllExceptions)
  readonly property var availableExceptions: opened ? Control.openClasses(Hyprland.toplevels.values, ignoredApps)
    .map(name => ({ value: "app:" + name, label: name }))
    .concat((service?.recentLayers ?? []).filter(name => !ignoredLayers.includes(name))
      .map(name => ({ value: "layer:" + name, label: strings.t("settings.layerChoice").arg(name) }))) : []
  readonly property string protectionStatus: service?.backendStatus ?? "unavailable"
  readonly property var popoutColors: Commons.Color.popups
  readonly property var spacing: Commons.Style.spacing
  readonly property var fontStyle: Commons.Style.font
  readonly property color foreground: popoutColors.text

  component SectionLabel: Text {
    Layout.fillWidth: true
    textFormat: Text.PlainText
    wrapMode: Text.WordWrap
    color: Qt.darker(root.foreground, 1.4)
    font.family: root.fontStyle.family
    font.pixelSize: root.fontStyle.caption
  }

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
    root.baselineRevealDuringIme = root.service.revealDuringIme === true
    root.draftRevealDuringIme = root.baselineRevealDuringIme
    root.baselinePrivacyEffect = root.service.privacyEffect
    root.draftPrivacyEffect = root.baselinePrivacyEffect
    root.baselineOptions = root.service.renderOptions
    root.draftBlurStrength = root.baselineOptions.blurStrength
    root.ignoredLayers = root.baselineOptions.ignoredLayers.slice()
    root.ignoredApps = root.baselineOptions.ignoredApps.slice()
    root.draftRevealDuringComposition = root.baselineOptions.revealDuringComposition
    root.revision = root.service.configRevision
    root.saveStatus = ""
    root.pendingClass = ""
    root.pendingException = ""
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
    root.showAllExceptions = false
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
    const next = Control.readClasses(root.draft.concat([value]), root.draftRevealDuringIme, root.draftPrivacyEffect, root.draftOptions)
    if (next === null) return false
    root.draft = next
    root.saveStatus = ""
    return true
  }

  function addException(value) {
    if (root.saving) return false
    const item = Control.exceptionEntry(value)
    if (!item) return false
    const names = item.kind === "layer" ? root.ignoredLayers : root.ignoredApps
    if (names.length >= 32 || names.includes(item.name)) return false
    const next = names.concat([item.name]).sort()
    if (item.kind === "layer") root.ignoredLayers = next
    else root.ignoredApps = next
    root.saveStatus = ""
    return true
  }

  function removeException(item) {
    if (item.kind === "layer") root.ignoredLayers = root.ignoredLayers.filter(name => name !== item.name)
    else root.ignoredApps = root.ignoredApps.filter(name => name !== item.name)
    root.saveStatus = ""
  }

  function save() {
    if (!root.ready || !root.dirty || root.saving || root.changedElsewhere || !root.revision) return
    root.waiting = true
    const result = root.service.saveConfig(root.draft, root.revision, root.draftRevealDuringIme, root.draftPrivacyEffect, root.draftOptions)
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
      if (root.opened && !root.dirty && !root.pendingClass && !root.pendingException && !root.waiting) root.reloadDraft()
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

          SectionLabel {
            text: strings.t("settings.title")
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
                && Control.readClasses(root.draft.concat([manual.text]), root.draftRevealDuringIme, root.draftPrivacyEffect, root.draftOptions) !== null
            onClicked: if (root.addClass(manual.text)) root.pendingClass = ""
          }
        }

        ColumnLayout {
          Layout.fillWidth: true
          spacing: root.spacing.xs

          SectionLabel { text: strings.t("settings.privacyEffect") }

          Ui.Dropdown {
            Layout.fillWidth: true
            label: strings.t("settings.privacyEffect")
            showLabel: false
            options: [
              { value: "theme", label: strings.t("settings.effectTheme") },
              { value: "frosted", label: strings.t("settings.effectFrosted") },
              { value: "window-blur", label: strings.t("settings.effectWindowBlur") }
            ]
            value: root.draftPrivacyEffect
            foreground: root.foreground
            enabled: root.ready && !root.saving
            Accessible.name: label
            onChanged: function(effect) {
              root.draftPrivacyEffect = effect
              root.saveStatus = ""
            }
          }

          Text {
            Layout.fillWidth: true
            visible: ((root.draftPrivacyEffect === "frosted" && !root.service?.privacyEffectsSupported)
                || (root.draftPrivacyEffect === "window-blur" && (!root.service?.windowBlurSupported
                    || (root.draftBlurStrength !== 72 && !root.service?.extendedOverlayOptionsSupported))))
              && ["on", "off", "empty"].includes(root.protectionStatus)
            text: strings.t("settings.effectUpgrade")
            textFormat: Text.PlainText
            wrapMode: Text.WordWrap
            color: root.foreground
            font.family: root.fontStyle.family
            font.pixelSize: root.fontStyle.bodySmall
          }
        }

        SectionLabel {
          visible: root.draftPrivacyEffect === "window-blur"
          text: strings.t("settings.blurStrength")
        }

        Ui.Dropdown {
          Layout.fillWidth: true
          visible: root.draftPrivacyEffect === "window-blur"
          label: strings.t("settings.blurStrength")
          showLabel: false
          options: [
            { value: "52", label: strings.t("settings.blurLight") },
            { value: "62", label: strings.t("settings.blurMedium") },
            { value: "72", label: strings.t("settings.blurStrong") }
          ]
          value: String(root.draftBlurStrength)
          foreground: root.foreground
          enabled: root.ready && !root.saving
          Accessible.name: label
          onChanged: function(value) {
            root.draftBlurStrength = Number(value)
            root.saveStatus = ""
          }
        }

        ColumnLayout {
          Layout.fillWidth: true
          spacing: root.spacing.xs

          SectionLabel { text: strings.t("settings.ignoredLayers") }

          ListView {
            id: exceptionList
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: 0
            Layout.preferredHeight: Math.min(count * appList.rowHeight + Math.max(0, count - 1) * spacing, Commons.Style.space(140))
            visible: count > 0
            model: root.exceptionPreview.items
            clip: true
            spacing: root.spacing.xs
            boundsBehavior: Flickable.StopAtBounds
            Controls.ScrollBar.vertical: Controls.ScrollBar {}

            delegate: RowLayout {
              id: exceptionRow
              required property var modelData
              required property int index
              width: exceptionList.width - Commons.Style.space(12)
              height: appList.rowHeight
              spacing: root.spacing.md

              Item {
                Layout.preferredWidth: Commons.Style.space(22)
                Layout.preferredHeight: Layout.preferredWidth

                Image {
                  id: exceptionIcon
                  anchors.fill: parent
                  source: exceptionRow.modelData.kind === "app" ? root.appIcon(exceptionRow.modelData.name) : ""
                  sourceSize: Qt.size(width * 2, height * 2)
                  fillMode: Image.PreserveAspectFit
                  asynchronous: true
                  visible: status === Image.Ready
                }
                Text {
                  anchors.centerIn: parent
                  visible: !exceptionIcon.visible
                  text: "󰀻"
                  textFormat: Text.PlainText
                  color: root.foreground
                  font.family: root.fontStyle.family
                  font.pixelSize: root.fontStyle.icon
                }
              }

              Text {
                Layout.fillWidth: true
                text: exceptionRow.modelData.kind === "layer" ? strings.t("settings.layerChoice").arg(exceptionRow.modelData.name) : exceptionRow.modelData.name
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
                Accessible.name: strings.t("settings.remove").arg(exceptionRow.modelData.name)
                onActiveFocusChanged: if (activeFocus) exceptionList.positionViewAtIndex(exceptionRow.index, ListView.Contain)
                onClicked: {
                  if (activeFocus) manualException.forceActiveFocus()
                  root.removeException(exceptionRow.modelData)
                }
              }
            }
          }

          Ui.Button {
            Layout.alignment: Qt.AlignLeft
            visible: root.exceptionPreview.remaining > 0
            text: root.showAllExceptions ? strings.t("settings.collapseApps")
              : strings.tn("settings.expandEntries", root.exceptionPreview.remaining)
                  .arg(Commons.I18n.formatNumber(root.exceptionPreview.remaining))
            foreground: root.foreground
            focusable: true
            onClicked: {
              root.showAllExceptions = !root.showAllExceptions
              if (!root.showAllExceptions) exceptionList.positionViewAtBeginning()
            }
          }

          Ui.Dropdown {
            Layout.fillWidth: true
            value: ""
            showLabel: false
            enabled: root.ready && !root.saving && root.availableExceptions.length > 0
            options: [{ value: "", label: strings.t(root.availableExceptions.length ? "settings.openExceptions" : "settings.noOpenExceptions") }]
              .concat(root.availableExceptions)
            onChanged: function(value) {
              if (value && !root.addException(value)) root.saveStatus = "invalid"
            }
          }

          RowLayout {
            Layout.fillWidth: true
            spacing: root.spacing.sm

            Ui.TextField {
              id: manualException
              Layout.fillWidth: true
              maximumLength: 262
              foreground: root.foreground
              enabled: root.ready && !root.saving
              text: root.pendingException
              placeholderText: strings.t("settings.layerPlaceholder")
              Accessible.name: placeholderText
              onTextEdited: root.pendingException = text
              onAccepted: if (root.addException(text)) root.pendingException = ""
            }

            Ui.Button {
              text: strings.t("settings.add")
              foreground: root.foreground
              bordered: true
              focusable: true
              enabled: root.ready && !root.saving && Control.exceptionEntry(root.pendingException) !== null
              onClicked: if (root.addException(manualException.text)) root.pendingException = ""
            }
          }

          Text {
            Layout.fillWidth: true
            text: strings.t(!root.service?.extendedOverlayOptionsSupported && ["on", "off", "empty"].includes(root.protectionStatus)
                ? "settings.effectUpgrade" : "settings.layerDescription")
            textFormat: Text.PlainText
            wrapMode: Text.WordWrap
            color: root.foreground
            font.family: root.fontStyle.family
            font.pixelSize: root.fontStyle.bodySmall
          }
        }

        Ui.Toggle {
          Layout.fillWidth: true
          label: strings.t("settings.revealDuringIme")
          description: strings.t(root.draftRevealDuringIme && !root.service?.typingHoverSupported
              && ["on", "off", "empty"].includes(root.protectionStatus)
            ? "settings.imeUpgrade" : "settings.imeDescription")
          foreground: root.foreground
          titleSize: root.fontStyle.body
          enabled: root.ready && !root.saving
          checked: root.draftRevealDuringIme
          Accessible.role: Accessible.CheckBox
          Accessible.name: label
          Accessible.checkable: true
          Accessible.checked: checked
          Accessible.onToggleAction: if (enabled) clicked()
          onClicked: {
            root.draftRevealDuringIme = !root.draftRevealDuringIme
            root.saveStatus = ""
          }
        }

        Ui.Toggle {
          Layout.fillWidth: true
          label: strings.t("settings.compositionHover")
          description: strings.t(root.draftRevealDuringComposition && !root.service?.compositionHoverSupported
              && ["on", "off", "empty"].includes(root.protectionStatus)
            ? "settings.imeUpgrade" : "settings.compositionDescription")
          foreground: root.foreground
          titleSize: root.fontStyle.body
          enabled: root.ready && !root.saving
          checked: root.draftRevealDuringComposition
          Accessible.role: Accessible.CheckBox
          Accessible.name: label
          Accessible.checkable: true
          Accessible.checked: checked
          Accessible.onToggleAction: if (enabled) clicked()
          onClicked: {
            root.draftRevealDuringComposition = !root.draftRevealDuringComposition
            root.saveStatus = ""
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
