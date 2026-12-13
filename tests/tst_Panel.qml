import QtQuick
import QtTest
import Quickshell.Hyprland
import "." as Omacy

Item {
  width: 560
  height: 900
  Omacy.Service { id: backend }
  Omacy.Panel { id: panel; service: backend; anchors.fill: parent }
  TextEdit { id: clipboardCheck; visible: false; textFormat: TextEdit.PlainText }

  TestCase {
    name: "OmacyPanel"
    when: windowShown
    function find(item, predicate) {
      if (predicate(item)) return item
      for (const child of item.children) {
        const result = find(child, predicate)
        if (result) return result
      }
      return null
    }
    function host() { return panel.children.find(child => child.loadedContent !== undefined) }
    function button(label) { return find(host().loadedContent, item => item.text === label && item.focusable) }
    function select(value) {
      const picker = find(host().loadedContent, item => item.options?.some(option => (option.value ?? option) === value))
      verify(!!picker)
      picker.open()
      tryVerify(() => picker.popupOpen)
      let index = picker.options.findIndex(option => (option.value ?? option) === picker.value)
      const to = picker.options.findIndex(option => (option.value ?? option) === value)
      if (index < 0) index = 0
      for (let i = 0; i < Math.abs(to - index); ++i) keyClick(to > index ? Qt.Key_Down : Qt.Key_Up)
      keyClick(Qt.Key_Return)
      tryVerify(() => !picker.popupOpen)
      return picker
    }
    function init() {
      Hyprland.toplevels = { values: [] }
      backend.recentLayers = []
      backend.readingKind = ""
      backend.configDirty = false
      backend.backendStatus = "on"
      backend.extendedOverlayOptionsSupported = backend.windowBlurSupported = true
      backend.privacyEffectsSupported = backend.typingHoverSupported = backend.compositionHoverSupported = true
      backend.applyConfig(0, JSON.stringify({classes:["agent"]}))
      panel.open("{}")
      tryVerify(() => !!host().loadedContent)
    }
    function cleanup() {
      if (backend.savingConfig) backend.finishRead(5, "")
      panel.close()
      wait(20)
    }
    function saveArgs() {
      const save = button("Save and apply")
      verify(save.enabled)
      save.clicked()
      verify(backend.savingConfig)
      return backend.data.find(o => o.command !== undefined).command
    }
    function test_clean_external_edit() {
      const edit = JSON.stringify({classes:["agent","chatgpt"],privacyEffect:"window-blur",blurStrength:52})
      backend.applyConfig(0,edit)
      panel.draftRevealDuringIme = true
      const args = saveArgs()
      compare(args[6], Qt.md5(edit))
      compare(JSON.parse(args[7]), ["agent","chatgpt"])
      compare(JSON.parse(args[9]), "window-blur")
      compare(JSON.parse(args[10]).blurStrength, 52)
    }
    function test_reload_preserves_dropdown_bindings() {
      const effect = select("window-blur")
      const strength = select("52")
      backend.applyConfig(0,JSON.stringify({classes:["other"],privacyEffect:"frosted",blurStrength:62}))
      verify(panel.changedElsewhere)
      verify(!button("Save and apply").enabled)
      panel.reloadDraft()
      compare(effect.value,"frosted")
      compare(strength.value,"62")
    }
    function test_exception_trigger_resets() {
      backend.recentLayers = ["ring-1","ring-2"]
      const choice = select("layer:ring-1")
      compare(panel.ignoredLayers, ["ring-1"])
      compare(choice.value,"")
    }
    function test_app_picker_excludes_both_lists() {
      Hyprland.toplevels = { values: ["agent","chatgpt","ring","ring"].map(id => ({wayland: {appId: id}})) }
      compare(panel.available, ["chatgpt", "ring"])
      const choice = select("chatgpt")
      compare(choice.value, "")
      compare(panel.draft, ["agent", "chatgpt"])
      compare(panel.availableExceptions.map(item => item.value), ["app:ring"])
      const exception = select("app:ring")
      compare(exception.value, "")
      compare(panel.ignoredApps, ["ring"])
      compare(panel.available, [])
      verify(!choice.enabled && !exception.enabled)
    }
    function test_save_pending() {
      const form = host().loadedContent
      const app = find(form, i => i.placeholderText === "App ID or Hyprland class")
      const layer = find(form, i => i.placeholderText === "App ID or layer:namespace")
      app.forceActiveFocus()
      for (const c of "chatgpt") keyClick(c)
      layer.forceActiveFocus()
      for (const c of "layer:openlogi") keyClick(c)
      const args = saveArgs()
      compare(JSON.parse(args[7]), ["agent","chatgpt"])
      compare(JSON.parse(args[10]).ignoredLayers, ["openlogi-action-ring"])
      backend.finishRead(5, "")
      compare(app.text, "chatgpt")
      compare(layer.text, "layer:openlogi")
    }
    function test_manual_add_multiple_and_save() {
      const field = find(host().loadedContent, i => i.placeholderText === "App ID or Hyprland class")
      field.forceActiveFocus()
      for (const id of ["chatgpt", "editor"]) {
        for (const c of id) keyClick(c)
        keyClick(Qt.Key_Return)
        compare(field.text, "")
      }
      compare(panel.draft, ["agent", "chatgpt", "editor"])
      const args = saveArgs()
      backend.finishRead(0, JSON.stringify({classes:JSON.parse(args[7])}))
      verify(!panel.changedElsewhere && !panel.dirty)
      compare(panel.saveStatus, "saved")
    }
    function test_invalid_pending_prevents_partial_save() {
      panel.draftPrivacyEffect = "frosted"
      panel.pendingException = "layer:*"
      panel.save()
      verify(!backend.savingConfig)
      compare(panel.pendingException, "layer:*")
    }
    function test_install_help_only_when_needed() {
      backend.backendStatus = "unavailable"
      const copy = button("Copy install command")
      verify(copy && copy.visible)
      verify(button("Reconnect").visible)
      const command = find(host().loadedContent, i => i.readOnly && i.text?.endsWith("/install.py"))
      verify(!!command && command.visible)
      copy.clicked()
      clipboardCheck.paste()
      compare(clipboardCheck.text, "python3 -I ~/.config/omarchy/plugins/io.github.infinifar.omacy/install.py")
      compare(copy.text, "Copied")
      backend.backendStatus = "on"
      verify(!copy.visible)
      backend.extendedOverlayOptionsSupported = false
      verify(copy.visible)
    }
    function test_pending_conflict() {
      host().widthCap = 320
      host().cap = 400
      panel.pendingException = "layer:ring"
      backend.applyConfig(0, JSON.stringify({classes:["other"]}))
      verify(panel.changedElsewhere)
      verify(!button("Save and apply").enabled)
      compare(panel.pendingException, "layer:ring")
      wait(50)
      const form = host().loadedContent
      const save = button("Save and apply")
      verify(save.mapToItem(form, save.width, save.height).x <= form.width)
      host().widthCap = 402
    }
    function test_add_both_lists_and_reject_overlap() {
      panel.pendingClass = "chatgpt"
      panel.addEntries(panel.pendingClass, "")
      compare(panel.pendingClass, "")
      panel.addEntries("", "chatgpt")
      compare(panel.ignoredApps, [])
      compare(panel.saveStatus, "overlap")
      panel.addEntries("", "app:action-ring")
      panel.addEntries("", "app:action-ring")
      compare(panel.ignoredApps, ["action-ring"])
      panel.addEntries("action-ring", "")
      compare(panel.draft, ["agent", "chatgpt"])
    }
    function test_short_screen() {
      backend.applyConfig(0,JSON.stringify({classes:["a","b","c","d","e","f"],privacyEffect:"window-blur",ignoredApps:["g","h","i","j","k"]}))
      panel.reloadDraft()
      panel.showAllApps = panel.showAllExceptions = true
      const form = host().loadedContent
      const list = find(form,i=>i.positionViewAtBeginning !== undefined)
      const other = find(form,i=>i !== list && i.positionViewAtBeginning !== undefined)
      const save = button("Save and apply")
      for (const height of [550,400]) {
        host().cap = height
        wait(60)
        verify(list.height >= list.rowHeight && other.height >= list.rowHeight)
        verify(save.mapToItem(form,0,save.height).y <= form.height)
        const scroll = find(form,i=>i.contentY !== undefined && i.contentHeight > height)
        verify(!!scroll)
        const before = save.mapToItem(form,0,0).y
        const toggle = find(form, i => i.label?.startsWith("Pause masking"))
        toggle.forceActiveFocus()
        tryVerify(() => scroll.contentY > 0 && toggle.mapToItem(scroll,0,toggle.height).y <= scroll.height + 1)
        keyClick(Qt.Key_Space)
        compare(panel.draftRevealDuringComposition, height === 550)
        compare(save.mapToItem(form,0,0).y, before)
        const field = find(form, i => i.placeholderText === "App ID or Hyprland class")
        field.forceActiveFocus()
        tryVerify(() => field.mapToItem(scroll,0,0).y >= -1)
      }
    }
    function test_wheel_rolls_form_over_collapsed_list() {
      host().cap = 400
      backend.applyConfig(0,JSON.stringify({classes:["agent","chatgpt","editor"],ignoredLayers:["ring"]}))
      const form = host().loadedContent
      wait(50)
      const scroll = find(form,i=>i.contentY !== undefined && i.contentHeight > form.height)
      const list = find(form,i=>i.positionViewAtBeginning !== undefined)
      compare(list.count, 2)
      scroll.contentY = 0
      mouseWheel(list, 15, 12, 0, -120)
      tryVerify(() => scroll.contentY > 0, 500)
    }
  }
}
