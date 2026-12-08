import QtTest
import "../Control.js" as Control

TestCase {
  name: "OmacyControl"

  function test_exactMatching() {
    const list = ["example.App", "example.app", " spaced ", "__proto__", "example.App", "窗口😀"]
    compare(Control.readConfig(JSON.stringify({ classes: list })),
            { classes: ["example.App", "example.app", " spaced ", "__proto__", "窗口😀"], revealDuringIme: false, privacyEffect: "theme", options: Control.readOptions() })
    compare(Control.readConfig('{"classes":[]}'), { classes: [], revealDuringIme: false, privacyEffect: "theme", options: Control.readOptions() })
    compare(Control.readConfig('{"class":[]}'), null)
    compare(Control.readConfig(""), null)
    compare(Control.readConfig("false"), null)
    compare(Control.readConfig("["), null)
    compare(Control.readConfig(" ".repeat(262144) + '{"classes":[]}'), null)
  }

  function test_classLimits() {
    const valid = "😀".repeat(64)
    compare(Control.utf8Length(valid), 256)
    compare(Control.readClasses([valid]), [valid])
    for (const value of ["", null, 5, valid + "x", "\u001f", "\u007f", "\u0080", "\u009f",
                         "\u2028", "\u2029", String.fromCharCode(0xd800), String.fromCharCode(0xdfff)])
      compare(Control.readClasses(["valid", value]), null)

    const classes = Array.from({ length: 128 }, (_, index) => "class-" + index)
    compare(Control.readClasses(classes.concat(classes)), classes)
    compare(Control.readClasses(classes.concat("another")), null)
    const escaped = classes.map((value, index) => '"'.repeat(255) + String.fromCharCode(0x100 + index))
    verify(escaped.every(value => Control.utf8Length(value) === 257))
    compare(Control.readClasses(escaped), null)
    const heavy = classes.map((value, index) => '"'.repeat(254) + String.fromCharCode(0x100 + index))
    verify(heavy.every(value => Control.utf8Length(value) === 256))
    verify(Control.utf8Length(Control.request(2147483647, false, heavy, "#ffffff")) > 65536)
    compare(Control.readClasses(heavy), null)
  }

  function test_openAppSuggestions() {
    const windows = [
      { lastIpcObject: { class: "chatgpt" }, wayland: { appId: "stale-app-id" } },
      { lastIpcObject: { class: "chatgpt" } },
      { lastIpcObject: { class: "org.omarchy.agent" } },
      { wayland: { appId: "App.With.Case" } },
      { lastIpcObject: { class: "invalid\n" } },
      null
    ]
    compare(Control.openClasses(windows, ["org.omarchy.agent"]), ["App.With.Case", "chatgpt"])
    compare(Control.openClasses(windows, ["org.omarchy.agent", "chatgpt"]), ["App.With.Case"])
  }

  function test_protectedAppPreview() {
    const apps = ["org.omarchy.agent", "chatgpt", "org.kde.kate", "firefox"]
    compare(Control.protectedAppPreview([], false), { items: [], remaining: 0 })
    compare(Control.protectedAppPreview(apps.slice(0, 2), false), { items: apps.slice(0, 2), remaining: 0 })
    compare(Control.protectedAppPreview(apps, false), { items: apps.slice(0, 2), remaining: 2 })
    compare(Control.protectedAppPreview(apps, true), { items: apps, remaining: 2 })
    compare(Control.protectedAppPreview(apps.slice(1), false), { items: apps.slice(1, 3), remaining: 1 })
    compare(apps.length, 4)
  }

  function test_stateAndWire() {
    compare(Control.readState('{"enabled":false,"classes":[]}'), { enabled: false, classes: [] })
    compare(Control.readState('{"enabled":"false","classes":[]}'), null)
    compare(Control.readState('{"enabled":true,"classes":[1]}'), null)
    const className = 'quote" and backslash\\'
    const line = Control.request(3, false, [className], "#223344")
    verify(line.endsWith("\n"))
    compare(line.indexOf("\n"), line.length - 1)
    compare(JSON.parse(line), { v: 1, seq: 3, enabled: false, classes: [className], tint: "#223344" })
  }

  function test_confirmedStatus() {
    function reply(seq, ok, enabled, count) {
      return JSON.stringify({ seq: seq, ok: ok, enabled: enabled, count: count })
    }
    compare(Control.acknowledgement(reply(1, true, true, 1), 2, false, 1).status, "stale")
    compare(Control.acknowledgement(reply(2, true, false, 0), 2, false, 1).status, "off")
    compare(Control.acknowledgement(reply(2, true, true, 0), 2, true, 0).status, "empty")
    compare(Control.acknowledgement(reply(2, true, true, 3), 2, true, 3).status, "on")
    for (const line of ["bad JSON", "[]", reply(0, true, true, 3), reply(2, false, true, 3),
                        reply(2, true, false, 0), reply(2, true, true, "3"), reply(2, true, true, 2)])
      compare(Control.acknowledgement(line, 2, true, 3).status, "unconfirmed")
  }

  function test_sharedTooltip() {
    const tag = '<img src="https://example.invalid/tracker">'
    compare(Control.readClasses([tag]), [tag])
    compare(Control.tooltip(["Window privacy", "", tag]),
            'Window privacy\n‹img src="https://example.invalid/tracker"›')
  }

  function test_imePreference() {
    compare(Control.readConfig('{"classes":["agent"]}'), { classes: ["agent"], revealDuringIme: false, privacyEffect: "theme", options: Control.readOptions() })
    compare(Control.readConfig('{"classes":["agent"],"revealDuringIme":true}'),
            { classes: ["agent"], revealDuringIme: true, privacyEffect: "theme", options: Control.readOptions() })
    compare(Control.readConfig('{"classes":["agent"],"revealDuringIme":"true"}'), null)
    compare(JSON.parse(Control.request(1, true, ["agent"], "#223344", true)).revealDuringIme, true)
    verify(!("revealDuringIme" in JSON.parse(Control.request(1, true, ["agent"], "#223344"))))
    compare(Control.acknowledgement('{"seq":1,"ok":true,"enabled":true,"count":1,"imeSupported":true}', 1, true, 1),
            { status: "on", imeSupported: true, privacyEffectsSupported: false, windowBlurSupported: false, typingHoverSupported: false, overlayOptionsSupported: false, compositionHoverSupported: false, extendedOverlayOptionsSupported: false })
    compare(Control.acknowledgement('{"seq":1,"ok":true,"enabled":true,"count":1}', 1, true, 1),
            { status: "on", imeSupported: false, privacyEffectsSupported: false, windowBlurSupported: false, typingHoverSupported: false, overlayOptionsSupported: false, compositionHoverSupported: false, extendedOverlayOptionsSupported: false })
    verify(Control.acknowledgement('{"seq":1,"ok":true,"enabled":true,"count":1,"typingHoverSupported":true}', 1, true, 1).typingHoverSupported)
  }

  function test_privacyEffect() {
    compare(Control.readConfig('{"classes":["agent"],"privacyEffect":"frosted"}'),
            { classes: ["agent"], revealDuringIme: false, privacyEffect: "frosted", options: Control.readOptions() })
    compare(Control.readConfig('{"classes":["agent"],"privacyEffect":null}'), null)
    compare(Control.readConfig('{"classes":["agent"],"privacyEffect":"glass"}'), null)
    compare(JSON.parse(Control.request(1, true, ["agent"], "#223344", true, "frosted")).privacyEffect, "frosted")
    verify(!("privacyEffect" in JSON.parse(Control.request(1, true, ["agent"], "#223344"))))
    verify(Control.acknowledgement('{"seq":1,"ok":true,"enabled":true,"count":1,"privacyEffectsSupported":true}',
                                   1, true, 1).privacyEffectsSupported)
    compare(Control.readConfig('{"classes":["agent"],"privacyEffect":"window-blur"}').privacyEffect, "window-blur")
    compare(Control.rendererEffect("window-blur", false), "theme")
    compare(Control.rendererEffect("window-blur", true), "window-blur")
    verify(Control.acknowledgement('{"seq":1,"ok":true,"enabled":true,"count":1,"windowBlurSupported":true}',
                                   1, true, 1).windowBlurSupported)
  }

  function test_blurStrengthAndLayerExceptions() {
    compare(Control.exceptionEntry("layer:openlogi"), { kind: "layer", name: "openlogi-action-ring" })
    compare(Control.exceptionEntry("layer:*"), null)
    compare(Control.exceptionEntry("Example.App"), { kind: "app", name: "Example.App" })
    compare(Control.readOptions({ ignoredLayers: ["openlogi\n"] }), null)
    compare(Control.readConfig('{"classes":[],"blurStrength":10}'), null)
    const options = Control.readConfig('{"classes":[],"blurStrength":52,"ignoredLayers":["openlogi"],"ignoredApps":["Example.App"]}').options
    const frame = JSON.parse(Control.request(1, true, [], "#223344", false, "window-blur", options))
    compare(frame.blurStrength, 52)
    compare(frame.ignoredLayers, ["openlogi-action-ring"])
    compare(frame.ignoredApps, ["Example.App"])
    compare(Control.readOptions({ blurStrength: 110 }).blurStrength, 72)
    compare(Control.rendererOptions(options, false).blurStrength, 72)
    compare(Control.rendererOptions(options, false).ignoredApps, undefined)
    const composing = Control.readConfig('{"classes":[],"revealDuringComposition":true}')
    verify(composing.options.revealDuringComposition && !composing.revealDuringIme)
    compare(Control.readConfig('{"classes":[],"revealDuringComposition":"true"}'), null)
  }
}
