import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import qs.Commons as Commons
import "Control.js" as Control

Item {
  id: root
  visible: false

  readonly property string configDir: (Quickshell.env("XDG_CONFIG_HOME")
      || Quickshell.env("HOME") + "/.config") + "/omacy"
  readonly property string statePath: (Quickshell.env("XDG_STATE_HOME")
      || Quickshell.env("HOME") + "/.local/state") + "/omacy/state.json"
  readonly property string readerPath: decodeURIComponent(String(Qt.resolvedUrl("helpers/read_file.py")).replace(/^file:\/\//, ""))
  readonly property string socketPath: {
    const runtime = Quickshell.env("XDG_RUNTIME_DIR") || ""
    const signature = Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE") || ""
    if (!runtime.startsWith("/") || !signature || signature.includes("/")
        || signature === "." || signature === "..") return ""
    return runtime + "/hypr/" + signature + "/.omacy.sock"
  }
  readonly property color maskColor: Commons.Color.background
  readonly property string tint: Qt.rgba(maskColor.r, maskColor.g, maskColor.b, 1).toString()
  onTintChanged: sendConfiguration()

  readonly property var defaultClasses: ["org.omarchy.agent"]
  property bool preferredEnabled: true
  property var classes: defaultClasses
  property bool revealDuringIme: false
  property bool typingHoverSupported: false
  property string privacyEffect: "theme"
  property bool privacyEffectsSupported: false
  property bool windowBlurSupported: false
  property bool compositionHoverSupported: false
  property bool extendedOverlayOptionsSupported: false
  property var recentLayers: []
  property var renderOptions: Control.readOptions()
  property string configIssue: ""
  property string configRevision: ""
  readonly property bool savingConfig: readingKind === "save-config"
  signal configSaveFinished(string result)
  property bool stateError: false
  property string backendStatus: "unavailable"
  property bool confirmedProtection: false
  // Hand off the click position to the shell's asynchronous panel loader.
  property var settingsOrigin: null

  property bool stateReady: false
  property bool stopping: false
  property bool configReady: false
  property string readingKind: ""
  property bool configDirty: false
  property bool configMissing: true
  property int sequence: 0
  property int pendingSeq: 0
  property int retryDelay: 1000
  property string replyFragment: ""
  property int fragmentBytes: 0

  function saveState() {
    stateFile.setText(JSON.stringify({ enabled: preferredEnabled, classes: classes }) + "\n")
  }

  function toggleProtection() {
    if (!configReady || stopping) return
    preferredEnabled = !preferredEnabled
    sendConfiguration()
    saveState()
  }

  function queueConfigRead() {
    configDirty = true
    if (stateReady && !stopping) reloadTimer.restart()
  }

  function readConfig() {
    readFile("config")
  }

  function saveConfig(draft, revision, revealIme = revealDuringIme, effect = privacyEffect, options = renderOptions) {
    if (!configReady || stopping || savingConfig) return "busy"
    if (revision === "" || revision !== configRevision || configDirty || readingKind)
      return "conflict"
    const validOptions = Control.readOptions(options)
    if (!validOptions || !Control.validPrivacyEffect(effect)) return "invalid"
    const next = Control.readClasses(draft, revealIme, effect, validOptions)
    if (next === null) return "invalid"
    readingKind = "save-config"
    readTimeout.restart()
    reader.exec(["/usr/bin/python3", "-I", "-S", readerPath, readingKind,
                 configWatcher.path, revision, JSON.stringify(next), JSON.stringify(revealIme), JSON.stringify(effect),
                 JSON.stringify(validOptions)])
    return ""
  }

  function readFile(kind) {
    if (readingKind || stopping) return
    readingKind = kind
    if (kind === "config") {
      configDirty = false
      // Re-arm the watcher when its parent directory has just been created.
      // With preload disabled, this only updates watches.
      configWatcher.reload()
    }
    const path = kind === "state" ? statePath : configWatcher.path
    readTimeout.restart()
    reader.exec(["/usr/bin/python3", "-I", "-S", readerPath, kind, path])
  }

  function finishRead(code, text) {
    if (!readingKind || stopping) return
    const kind = readingKind
    readingKind = ""
    readTimeout.stop()
    if (kind === "save-config") {
      if (code === 0) {
        applyConfig(code, text)
        configSaveFinished("saved")
      } else {
        configSaveFinished(code === 6 ? "conflict" : code === 4 ? "invalid" : "failed")
      }
      queueConfigRead()
      return
    }
    // The reader emits only validated, bounded UTF-8. Exit 3 means missing,
    // exit 4 means invalid input, and other failures are I/O errors.
    if (kind === "state") {
      const state = code === 0 ? Control.readState(text) : null
      stateError = state === null && code !== 3
      if (state !== null) {
        preferredEnabled = state.enabled
        classes = state.classes
      }
      stateReady = true
      Qt.callLater(root.readConfig)
      return
    }
    // An atomic replace may land while the old descriptor is still being read.
    if (configDirty) {
      reloadTimer.restart()
      return
    }
    applyConfig(code, text)
  }

  function applyConfig(code, text) {
    const missing = code === 3
    configMissing = missing || (code !== 0 && code !== 4)
    const next = missing ? { classes: defaultClasses, revealDuringIme: false, privacyEffect: "theme", options: Control.readOptions() }
      : (code === 0 ? Control.readConfig(text) : null)
    configIssue = next !== null ? "" : (code === 0 || code === 4 ? "invalid" : "unreadable")
    const classesChanged = next !== null && JSON.stringify(next.classes) !== JSON.stringify(classes)
    const imeChanged = next !== null && next.revealDuringIme !== revealDuringIme
    const effectChanged = next !== null && next.privacyEffect !== privacyEffect
    const optionsChanged = next !== null && JSON.stringify(next.options) !== JSON.stringify(renderOptions)
    if (classesChanged) {
      classes = next.classes
      saveState()
    }
    if (imeChanged) revealDuringIme = next.revealDuringIme
    if (effectChanged) privacyEffect = next.privacyEffect
    if (optionsChanged) renderOptions = next.options
    // Revision listeners synchronously copy the complete settings into a clean draft.
    configRevision = next === null ? "" : missing ? "missing" : Qt.md5(text)
    if (!configReady) {
      configReady = true
      if (socketPath) channel.connected = true
    } else if (classesChanged || imeChanged || effectChanged || optionsChanged) {
      sendConfiguration()
    }
  }

  function sendConfiguration() {
    if (!configReady || stopping || !channel.connected || retryTimer.running) return
    sequence = sequence === 2147483647 ? 1 : sequence + 1
    pendingSeq = sequence
    backendStatus = "pending"
    ackTimer.restart()
    const effect = Control.rendererEffect(privacyEffect, windowBlurSupported)
    const options = Control.rendererOptions(renderOptions, extendedOverlayOptionsSupported)
    channel.write(Control.request(pendingSeq, preferredEnabled, classes, tint, revealDuringIme, effect, options))
    channel.flush()
  }

  function connectionFailed(status) {
    if (stopping) return
    confirmedProtection = false
    typingHoverSupported = false
    privacyEffectsSupported = false
    windowBlurSupported = false
    compositionHoverSupported = false
    extendedOverlayOptionsSupported = false
    ackTimer.stop()
    pendingSeq = 0
    replyFragment = ""
    fragmentBytes = 0
    if (retryTimer.running || !socketPath) return
    backendStatus = status
    retryTimer.interval = retryDelay
    retryDelay = Math.min(60000, retryDelay * 2)
    retryTimer.start()
  }

  function reconnect() {
    if (!configReady || stopping || !socketPath || channel.connected) return
    retryTimer.stop()
    retryDelay = 1000
    channel.connected = true
  }

  function rejectConnection() {
    connectionFailed("unconfirmed")
    channel.connected = false
  }

  function receive(chunk) {
    if (stopping || retryTimer.running || !channel.connected) return
    let start = 0
    while (start < chunk.length) {
      const end = chunk.indexOf("\n", start)
      const stop = end === -1 ? chunk.length : end
      if (stop - start + fragmentBytes >= 65536) {
        rejectConnection()
        return
      }
      const part = chunk.slice(start, stop)
      const bytes = fragmentBytes + Control.utf8Length(part)
      if (bytes >= 65536) {
        rejectConnection()
        return
      }
      if (end === -1) {
        replyFragment += part
        fragmentBytes = bytes
        return
      }
      const result = Control.acknowledgement(replyFragment + part, pendingSeq, preferredEnabled, classes.length)
      replyFragment = ""
      fragmentBytes = 0
      if (result.status === "unconfirmed") {
        rejectConnection()
        return
      }
      if (result.status !== "stale") {
        const switchToWindowBlur = privacyEffect === "window-blur" && !windowBlurSupported && result.windowBlurSupported
        const applyExtendedOptions = !extendedOverlayOptionsSupported && result.extendedOverlayOptionsSupported
          && (renderOptions.blurStrength !== 72 || renderOptions.ignoredApps.length > 0)
        pendingSeq = 0
        ackTimer.stop()
        retryDelay = 1000
        typingHoverSupported = result.typingHoverSupported
        privacyEffectsSupported = result.privacyEffectsSupported
        windowBlurSupported = result.windowBlurSupported
        compositionHoverSupported = result.compositionHoverSupported
        extendedOverlayOptionsSupported = result.extendedOverlayOptionsSupported
        backendStatus = result.status
        confirmedProtection = result.status === "on" || result.status === "empty"
        if (switchToWindowBlur || applyExtendedOptions) sendConfiguration()
      }
      start = end + 1
    }
  }

  Connections {
    target: Hyprland
    function onRawEvent(event) {
      if (event?.name !== "openlayer") return
      const name = Control.layerName(String(event.data ?? ""))
      if (name !== null) root.recentLayers = [name].concat(root.recentLayers.filter(value => value !== name)).slice(0, 32)
    }
  }

  FileView {
    id: stateFile
    path: root.statePath
    preload: false
    blockWrites: true
    atomicWrites: true
    printErrors: false
    onSaveFailed: root.stateError = true
    onSaved: root.stateError = false
  }

  FileView {
    id: configWatcher
    path: root.configDir + "/config.json"
    preload: false
    watchChanges: true
    printErrors: false
    onFileChanged: root.queueConfigRead()
  }

  // FileView watches a file and its immediate parent. Also observe creation
  // of the omacy directory when users start with the built-in rules.
  FileView {
    path: root.configMissing ? root.configDir : ""
    preload: false
    watchChanges: true
    printErrors: false
    onFileChanged: root.queueConfigRead()
  }
  Timer {
    id: reloadTimer
    interval: 100
    onTriggered: root.readConfig()
  }

  Process {
    id: reader
    stdout: StdioCollector { id: output; waitForEnd: true }
    onExited: function(code, status) {
      if (root && !root.stopping) root.finishRead(status === 0 ? code : 5, output.text)
    }
    // FailedToStart emits runningChanged without an exit signal in Quickshell.
    onRunningChanged: if (root && !root.stopping && !reader.running && root.readingKind) root.finishRead(5, "")
  }
  Timer {
    id: readTimeout
    interval: 5000
    onTriggered: {
      if (reader.running) reader.running = false
      else root.finishRead(5, "")
    }
  }

  Socket {
    id: channel
    path: root.socketPath
    parser: SplitParser {
      // Bound incomplete lines even when a peer never sends a newline.
      splitMarker: ""
      onRead: function(chunk) { root.receive(chunk) }
    }
    onError: root.connectionFailed("unavailable")
    onConnectionStateChanged: {
      if (channel.connected) {
        retryTimer.stop()
        root.sendConfiguration()
      } else {
        root.connectionFailed("unavailable")
      }
    }
  }
  Timer {
    id: retryTimer
    onTriggered: {
      if (channel.connected) channel.connected = false
      else channel.connected = true
    }
  }
  Timer {
    id: ackTimer
    interval: 3000
    onTriggered: root.rejectConnection()
  }

  Component.onCompleted: readFile("state")
  Component.onDestruction: {
    root.stopping = true
    channel.connected = false
  }
}
