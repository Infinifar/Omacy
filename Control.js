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

function request(seq, enabled, classes, tint) {
  return JSON.stringify({ v: 1, seq: seq, enabled: enabled, classes: classes, tint: tint }) + "\n"
}

function readClasses(input) {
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
  if (utf8Length(request(2147483647, false, classes, "#ffffff")) > 65536) return null
  return classes
}

function readConfig(text) {
  // Escaped Unicode in a hand-written file can be larger than the wire form.
  if (text.length > 262144 || utf8Length(text) > 262144) return null
  try {
    const config = JSON.parse(text)
    return config ? readClasses(config.classes) : null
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
    return "unconfirmed"
  }
  if (!reply || !Number.isInteger(reply.seq) || reply.seq < 1 || reply.seq > 2147483647)
    return "unconfirmed"
  if (reply.seq !== pendingSeq) return "stale"
  if (reply.ok !== true || reply.enabled !== preferredEnabled
      || reply.count !== (preferredEnabled ? ruleCount : 0)) return "unconfirmed"
  if (!preferredEnabled) return "off"
  return ruleCount === 0 ? "empty" : "on"
}

function tooltip(lines) {
  // The shared tooltip owns its Text format. Only local catalog strings and
  // formatted counts reach it, and literal angle brackets cannot open tags.
  return lines.filter(line => line.length > 0).join("\n").replace(/</g, "‹").replace(/>/g, "›")
}
