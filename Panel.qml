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
  readonly property bool dirty: !!pendingClass || !!pendingException
    || draftRevealDuringIme !== baselineRevealDuringIme
    || draftPrivacyEffect !== baselinePrivacyEffect
    || JSON.stringify(draftOptions) !== JSON.stringify(baselineOptions)
    || JSON.stringify(draft) !== JSON.stringify(baselineClasses)
  readonly property var draftOptions: ({ blurStrength: draftBlurStrength, ignoredLayers: ignoredLayers, ignoredApps: ignoredApps,
                                         revealDuringComposition: draftRevealDuringComposition })
  readonly property var available: opened ? Control.openClasses(Hyprland.toplevels.values, draft.concat(ignoredApps)) : []
  readonly property var appPreview: Control.protectedAppPreview(draft, showAllApps)
  readonly property var exceptionPreview: Control.protectedAppPreview(
    ignoredApps.map(name => ({ kind: "app", name: name })).concat(ignoredLayers.map(name => ({ kind: "layer", name: name }))), showAllExceptions)
  readonly property var availableExceptions: opened ? Control.openClasses(Hyprland.toplevels.values, ignoredApps.concat(draft))
    .map(name => ({ value: "app:" + name, label: name }))
    .concat((service?.recentLayers ?? []).filter(name => !ignoredLayers.includes(name))
      .map(name => ({ value: "layer:" + name, label: strings.t("settings.layerChoice").arg(name) }))) : []
  readonly property string protectionStatus: service?.backendStatus ?? "unavailable"
  readonly property bool disconnected: protectionStatus === "unavailable" || protectionStatus === "unconfirmed"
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

  component RuleEditor: ColumnLayout {
    id: editor
    required property bool exceptions
    readonly property var preview: exceptions ? root.exceptionPreview : root.appPreview
    readonly property var choices: exceptions ? root.availableExceptions : root.available
    readonly property bool expanded: exceptions ? root.showAllExceptions : root.showAllApps
    readonly property string prompt: exceptions
      ? (choices.length ? "settings.openExceptions" : "settings.noOpenExceptions")
      : (choices.length ? "settings.openApps" : "settings.noOpenApps")
    Layout.fillWidth: true
    spacing: root.spacing.xs

    function add(value) {
      if (exceptions) root.addEntries("", value)
      else root.addEntries(value, "")
    }
    function contains(value) {
      if (!exceptions) return root.draft.includes(value)
      const entry = Control.exceptionEntry(value)
      return !!entry && (entry.kind === "layer" ? root.ignoredLayers : root.ignoredApps).includes(entry.name)
    }

    ListView {
      id: appList
      Layout.fillWidth: true
      readonly property int rows: Math.min(count, editor.exceptions ? 4 : 5)
      Layout.preferredHeight: rows * rowHeight + Math.max(0, rows - 1) * spacing
      visible: count > 0
      model: editor.preview.items
      clip: true
      spacing: root.spacing.xs
      boundsBehavior: Flickable.StopAtBounds
      readonly property real rowHeight: Math.max(root.spacing.controlHeight, Commons.Style.space(30))
      Controls.ScrollBar.vertical: Controls.ScrollBar {}

      delegate: RowLayout {
        id: entry
        required property var modelData
        readonly property bool isLayer: editor.exceptions && modelData.kind === "layer"
        readonly property string appId: editor.exceptions ? modelData.name : modelData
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
            source: entry.isLayer ? "" : root.appIcon(entry.appId)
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
          text: entry.isLayer ? strings.t("settings.layerChoice").arg(entry.appId) : entry.appId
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
          Accessible.name: strings.t("settings.remove").arg(entry.appId)
          onActiveFocusChanged: if (activeFocus) appList.positionViewAtIndex(entry.index, ListView.Contain)
          onClicked: {
            if (activeFocus) manual.forceActiveFocus()
            if (editor.exceptions) root.removeException(entry.modelData)
            else root.draft = root.draft.filter(value => value !== entry.appId)
            root.saveStatus = ""
          }
        }
      }
    }

    Ui.Button {
      Layout.alignment: Qt.AlignLeft
      visible: editor.preview.remaining > 0
      text: editor.expanded ? strings.t("settings.collapseApps")
        : strings.tn(editor.exceptions ? "settings.expandEntries" : "settings.expandApps", editor.preview.remaining)
            .arg(Commons.I18n.formatNumber(editor.preview.remaining))
      iconText: editor.expanded ? "󰅃" : "󰅀"
      foreground: root.foreground
      focusable: true
      onClicked: {
        if (editor.exceptions) root.showAllExceptions = !root.showAllExceptions
        else root.showAllApps = !root.showAllApps
        if (!editor.expanded) appList.positionViewAtBeginning()
      }
    }

    Ui.Dropdown {
      id: chooser
      Layout.fillWidth: true
      enabled: root.ready && editor.choices.length > 0 && !root.saving
      showLabel: false
      Accessible.name: strings.t(editor.prompt)
      value: ""
      options: [{ value: "", label: strings.t(editor.prompt) }]
        .concat(editor.choices)
      onChanged: function(value) {
        chooser.value = ""
        if (value) editor.add(value)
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
        maximumLength: editor.exceptions ? 262 : 256
        text: editor.exceptions ? root.pendingException : root.pendingClass
        placeholderText: strings.t(editor.exceptions ? "settings.layerPlaceholder" : "settings.classPlaceholder")
        Accessible.name: placeholderText
        focus: !editor.exceptions
        onTextEdited: {
          if (editor.exceptions) root.pendingException = text
          else root.pendingClass = text
          root.saveStatus = ""
        }
        onAccepted: if (text) editor.add(text)
      }

      Ui.Button {
        text: strings.t("settings.add")
        foreground: root.foreground
        focusable: true
        bordered: true
        enabled: root.ready && !root.saving && !!manual.text && !editor.contains(manual.text)
        onClicked: editor.add(manual.text)
      }
    }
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

  function withEntries(app, exception) {
    return Control.withEntries(draft, draftOptions, app, exception, draftRevealDuringIme, draftPrivacyEffect)
  }

  function addEntries(app, exception) {
    if (!root.ready || root.saving) return
    const next = withEntries(app, exception)
    root.saveStatus = next.error ?? ""
    if (next.error) return
    if (app) {
      root.draft = next.classes
      if (app === root.pendingClass) root.pendingClass = ""
    }
    if (exception) {
      root.ignoredLayers = next.options.ignoredLayers
      root.ignoredApps = next.options.ignoredApps
      if (exception === root.pendingException) root.pendingException = ""
    }
  }

  function removeException(item) {
    if (item.kind === "layer") root.ignoredLayers = root.ignoredLayers.filter(name => name !== item.name)
    else root.ignoredApps = root.ignoredApps.filter(name => name !== item.name)
    root.saveStatus = ""
  }

  function save() {
    if (!root.ready || !root.dirty || root.saving || root.changedElsewhere || !root.revision) return
    const next = withEntries(root.pendingClass, root.pendingException)
    if (next.error) {
      root.saveStatus = next.error
      return
    }
    root.waiting = true
    const result = root.service.saveConfig(next.classes, root.revision, root.draftRevealDuringIme, root.draftPrivacyEffect, next.options)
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
      if (root.opened && !root.dirty && !root.waiting) root.reloadDraft()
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
      implicitHeight: layout.implicitHeight
      focus: true
      LayoutMirroring.enabled: Commons.I18n.rightToLeft
      LayoutMirroring.childrenInherit: true

      Keys.onEscapePressed: root.close()
      ColumnLayout {
        id: layout
        anchors.fill: parent
        spacing: root.spacing.md

        Flickable {
          id: scroll
          Layout.fillWidth: true
          Layout.fillHeight: true
          Layout.minimumHeight: 0
          Layout.preferredHeight: fields.implicitHeight
          clip: true
          contentWidth: width
          contentHeight: fields.implicitHeight
          boundsBehavior: Flickable.StopAtBounds
          flickableDirection: Flickable.VerticalFlick
          Controls.ScrollBar.vertical: Controls.ScrollBar {
            policy: scroll.contentHeight > scroll.height ? Controls.ScrollBar.AlwaysOn : Controls.ScrollBar.AlwaysOff
          }

          // Keep keyboard navigation in view when the form is taller than the output.
          function followFocus() {
            const item = form.Window.window?.activeFocusItem
            if (!item || scroll.contentHeight <= scroll.height) return
            let ancestor = item
            while (ancestor && ancestor !== fields) ancestor = ancestor.parent
            if (!ancestor) return
            const y = item.mapToItem(fields, 0, 0).y
            if (y < contentY) contentY = Math.max(0, y)
            else if (y + item.height > contentY + height)
              contentY = Math.min(contentHeight - height, y + item.height - height)
          }
          Connections {
            target: form.Window.window
            function onActiveFocusItemChanged() { Qt.callLater(scroll.followFocus) }
          }

          Connections {
            target: root
            function onOpenedChanged() { if (root.opened) scroll.contentY = 0 }
          }

          ColumnLayout {
            id: fields
            width: scroll.width - (scroll.contentHeight > scroll.height ? Commons.Style.space(12) : 0)
            spacing: root.spacing.md

            ColumnLayout {
              Layout.fillWidth: true
              spacing: root.spacing.xs
              visible: root.ready && (root.disconnected ||
                (root.protectionStatus !== "pending" && !root.service?.extendedOverlayOptionsSupported))

              SectionLabel { text: strings.t("settings.installHelp") }
              TextEdit {
                id: installCommand
                Layout.fillWidth: true
                readOnly: true
                selectByMouse: true
                textFormat: TextEdit.PlainText
                wrapMode: TextEdit.WrapAnywhere
                color: root.foreground
                font.family: root.fontStyle.family
                font.pixelSize: root.fontStyle.bodySmall
                text: "python3 -I ~/.config/omarchy/plugins/io.github.infinifar.omacy/install.py"
              }
              RowLayout {
                Layout.fillWidth: true
                spacing: root.spacing.sm
                Ui.Button {
                  Layout.fillWidth: true
                  text: strings.t(copyNotice.running ? "settings.copied" : "settings.copyInstall")
                  focusable: true
                  bordered: true
                  Timer { id: copyNotice; interval: 1800 }
                  onClicked: {
                    installCommand.selectAll()
                    installCommand.copy()
                    installCommand.deselect()
                    copyNotice.restart()
                  }
                }
                Ui.Button {
                  visible: root.disconnected
                  text: strings.t("settings.reconnect")
                  focusable: true
                  onClicked: root.service.reconnect()
                }
              }
            }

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

            RuleEditor { exceptions: false }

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
                  this.value = Qt.binding(() => root.draftPrivacyEffect)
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
                this.value = Qt.binding(() => String(root.draftBlurStrength))
                root.saveStatus = ""
              }
            }

            ColumnLayout {
              Layout.fillWidth: true
              spacing: root.spacing.xs

              SectionLabel { text: strings.t("settings.ignoredLayers") }

              RuleEditor { exceptions: true }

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
          Layout.fillWidth: true
          spacing: root.spacing.sm
          Ui.Button {
            Layout.fillWidth: true
            visible: root.changedElsewhere || root.saveStatus === "conflict"
            enabled: !root.saving
            text: strings.t("settings.reload")
            foreground: root.foreground
            focusable: true
            onClicked: root.reloadDraft()
          }
          Item { Layout.fillWidth: true; visible: !root.changedElsewhere && root.saveStatus !== "conflict" }
          Ui.Button {
            text: strings.t(root.dirty ? "settings.cancel" : "settings.close")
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
