function utf8Length(text) {
  let size = 0
  for (let index = 0; index < text.length; ++index) {
    const point = text.codePointAt(index)
    if (point >= 0xd800 && point <= 0xdfff) return Infinity
    if (point <= 0x7f) size += 1
    else if (point <= 0x7ff) size += 2
    else if (point <= 0xffff) size += 3
    else {
      size += 4
      ++index
    }
  }
  return size
}

function validPrivacyEffect(value) {
  return value === "theme" || value === "frosted" || value === "window-blur"
}

function rendererEffect(selected, windowBlurSupported) {
  return selected === "window-blur" && !windowBlurSupported ? "theme" : selected
}

function readOptions(config = {}) {
  const strength = config.blurStrength === undefined ? 72 : config.blurStrength
  if (![52, 62, 72, 90, 110].includes(strength)) return null
  const layers = config.ignoredLayers === undefined ? [] : config.ignoredLayers
  if (!Array.isArray(layers) || layers.length > 32) return null
  if (config.revealDuringComposition !== undefined && typeof config.revealDuringComposition !== "boolean") return null
  const normalized = new Set()
  for (const layer of layers) {
    const name = layerName(layer)
    if (name === null) return null
    normalized.add(name)
  }
  const apps = config.ignoredApps === undefined ? [] : config.ignoredApps
  if (!Array.isArray(apps) || apps.length > 32) return null
  const ignoredApps = readClasses(apps)
  if (ignoredApps === null) return null
  return { blurStrength: Math.min(strength, 72), ignoredLayers: Array.from(normalized).sort(), ignoredApps: ignoredApps.sort(),
           revealDuringComposition: config.revealDuringComposition === true }
}

function layerName(value) {
  if (typeof value !== "string" || !value.length || value.length > 128 || /[^A-Za-z0-9._-]/.test(value)) return null
  return value === "openlogi" ? "openlogi-action-ring" : value
}

function exceptionEntry(text) {
  if (text.startsWith("layer:")) {
    const name = layerName(text.slice(6))
    return name === null ? null : { kind: "layer", name: name }
  }
  const name = text.startsWith("app:") ? text.slice(4) : text
  return readClasses([name]) === null ? null : { kind: "app", name: name }
}

// Validate both edits as one transaction. An invalid entry must not cause
// Save and apply to silently drop either field or write a partial draft.
function withEntries(classes, options, app, exception, revealIme, effect) {
  const next = Object.assign({}, options)
  const entry = exception ? exceptionEntry(exception) : null
  if (exception && !entry) return { error: "invalid" }
  if (entry) {
    const key = entry.kind === "layer" ? "ignoredLayers" : "ignoredApps"
    if (!next[key].includes(entry.name)) next[key] = next[key].concat(entry.name).sort()
  }
  const ids = app ? classes.concat(app) : classes
  if ((app && next.ignoredApps.includes(app)) || (entry?.kind === "app" && ids.includes(entry.name)))
    return { error: "overlap" }
  const checked = readOptions(next)
  if (!checked) return { error: "invalid" }
  const result = readClasses(ids, revealIme, effect, checked)
  return result === null ? { error: "invalid" } : { classes: result, options: checked }
}

function rendererOptions(options, extended) {
  if (extended) return options
  return { blurStrength: 72, ignoredLayers: options.ignoredLayers, revealDuringComposition: options.revealDuringComposition }
}

function request(seq, enabled, classes, tint, revealDuringIme = false, privacyEffect = "theme", options = {}) {
  const frame = { v: 1, seq: seq, enabled: enabled, classes: classes, tint: tint }
  if (revealDuringIme) frame.revealDuringIme = true
  if (privacyEffect !== "theme") frame.privacyEffect = privacyEffect
  if (options.blurStrength !== undefined) frame.blurStrength = options.blurStrength
  if (options.ignoredLayers?.length) frame.ignoredLayers = options.ignoredLayers
  if (options.ignoredApps?.length) frame.ignoredApps = options.ignoredApps
  if (options.revealDuringComposition) frame.revealDuringComposition = true
  return JSON.stringify(frame) + "\n"
}

function readClasses(input, revealDuringIme = false, privacyEffect = "theme", options = {}) {
  if (!Array.isArray(input)) return null
  const unique = new Set()
  for (const value of input) {
    if (typeof value !== "string" || !value.length || value.length > 256
        || /[\u0000-\u001f\u007f-\u009f\u2028\u2029]/.test(value)
        || utf8Length(value) > 256) return null
    unique.add(value)
    if (unique.size > 128) return null
  }
  const classes = Array.from(unique)
  // Reserve space for the longest sequence number, JSON escapes and the newline.
  if (utf8Length(request(2147483647, false, classes, "#ffffff", revealDuringIme, privacyEffect, options)) > 65536) return null
  return classes
}

function readConfig(text) {
  // Escaped Unicode in a hand-written file can be larger than the wire form.
  if (text.length > 262144 || utf8Length(text) > 262144) return null
  try {
    const config = JSON.parse(text)
    if (!config || (config.revealDuringIme !== undefined && typeof config.revealDuringIme !== "boolean"))
      return null
    const privacyEffect = config.privacyEffect === undefined ? "theme" : config.privacyEffect
    if (!validPrivacyEffect(privacyEffect)) return null
    const options = readOptions(config)
    if (!options) return null
    const revealDuringIme = config.revealDuringIme === true
    const classes = readClasses(config.classes, revealDuringIme, privacyEffect, options)
    return classes === null ? null : { classes: classes, revealDuringIme: revealDuringIme, privacyEffect: privacyEffect, options: options }
  } catch (error) {
    return null
  }
}

function openClasses(toplevels, draft) {
  const known = new Set(draft)
  const available = []
  for (const window of toplevels) {
    const id = window?.lastIpcObject?.class || window?.wayland?.appId
    if (!known.has(id) && readClasses([id]) !== null) {
      known.add(id)
      available.push(id)
    }
  }
  return available.sort()
}

function protectedAppPreview(classes, expanded) {
  const previewSize = 2
  return {
    items: expanded ? classes : classes.slice(0, previewSize),
    remaining: Math.max(0, classes.length - previewSize)
  }
}

function readState(text) {
  if (text.length > 65536) return null
  try {
    const state = JSON.parse(text)
    if (!state || typeof state.enabled !== "boolean") return null
    const classes = readClasses(state.classes)
    return classes === null ? null : { enabled: state.enabled, classes: classes }
  } catch (error) {
    return null
  }
}

function acknowledgement(line, pendingSeq, preferredEnabled, ruleCount) {
  let reply
  try {
    reply = JSON.parse(line)
  } catch (error) {
    return { status: "unconfirmed", imeSupported: false }
  }
  if (!reply || !Number.isInteger(reply.seq) || reply.seq < 1 || reply.seq > 2147483647)
    return { status: "unconfirmed", imeSupported: false }
  if (reply.seq !== pendingSeq) return { status: "stale", imeSupported: false }
  if (reply.ok !== true || reply.enabled !== preferredEnabled
      || reply.count !== (preferredEnabled ? ruleCount : 0))
    return { status: "unconfirmed", imeSupported: false }
  const status = !preferredEnabled ? "off" : ruleCount === 0 ? "empty" : "on"
  return { status: status, imeSupported: reply.imeSupported === true, privacyEffectsSupported: reply.privacyEffectsSupported === true,
           windowBlurSupported: reply.windowBlurSupported === true, typingHoverSupported: reply.typingHoverSupported === true,
           overlayOptionsSupported: reply.overlayOptionsSupported === true, compositionHoverSupported: reply.compositionHoverSupported === true,
           extendedOverlayOptionsSupported: reply.extendedOverlayOptionsSupported === true }
}

function tooltip(lines) {
  // The shared tooltip owns its Text format. Only local catalog strings and
  // formatted counts reach it, and literal angle brackets cannot open tags.
  return lines.filter(line => line.length > 0).join("\n").replace(/</g, "‹").replace(/>/g, "›")
}
