// Helpers for adapting Quickshell's shared DesktopEntries objects.
//
// Omarchy already maintains a live desktop-entry library for its launcher.
// The plugin consumes that library through bar.shell.appLibrary so app
// discovery, hidden-entry filtering, and icon lookup remain native to the
// shell. These helpers also parse a raw desktop entry for standalone tests and
// for older shells that expose only the file contents.

function text(value) {
  return String(value === undefined || value === null ? "" : value).replace(/^\s+|\s+$/g, "")
}

function shellQuote(value) {
  var string = String(value)
  if (string === "") return "''"
  return "'" + string.replace(/'/g, "'\\''") + "'"
}

function tokenizeExec(value) {
  var source = String(value || "")
  var tokens = []
  var current = ""
  var quote = ""
  var escaped = false

  for (var i = 0; i < source.length; i++) {
    var character = source.charAt(i)
    if (escaped) {
      current += character
      escaped = false
      continue
    }
    if (character === "\\") {
      escaped = true
      continue
    }
    if (quote) {
      if (character === quote) quote = ""
      else current += character
      continue
    }
    if (character === "'" || character === '"') {
      quote = character
      continue
    }
    if (/\s/.test(character)) {
      if (current !== "") {
        tokens.push(current)
        current = ""
      }
      continue
    }
    current += character
  }
  if (escaped) current += "\\"
  if (current !== "") tokens.push(current)
  return tokens
}

function cleanExec(value) {
  var tokens = tokenizeExec(value)
  var result = []
  for (var i = 0; i < tokens.length; i++) {
    var token = tokens[i]
    if (/^%[fFuUdDicCkKvV]$/.test(token)) continue
    token = token.replace(/%[fFuUdDicCkKvV]/g, "")
    if (token !== "") result.push(shellQuote(token))
  }
  return result.join(" ")
}

function parseBoolean(value) {
  return ["true", "1", "yes", "on"].indexOf(text(value).toLowerCase()) >= 0
}

function parseDesktopEntry(raw, sourcePath) {
  var lines = String(raw || "").split(/\r?\n/)
  var inDesktopEntry = false
  var values = {}

  for (var i = 0; i < lines.length; i++) {
    var line = lines[i].replace(/^\s+|\s+$/g, "")
    if (line.charAt(0) === "[" && line.charAt(line.length - 1) === "]") {
      inDesktopEntry = line === "[Desktop Entry]"
      continue
    }
    if (!inDesktopEntry || !line || line.charAt(0) === "#") continue
    var equals = line.indexOf("=")
    if (equals <= 0) continue
    values[line.slice(0, equals)] = line.slice(equals + 1)
  }

  if (parseBoolean(values.Hidden) || parseBoolean(values.NoDisplay)
      || parseBoolean(values.Terminal)) return null
  if (values.Type && values.Type !== "Application") return null

  var name = text(values.Name)
  var command = cleanExec(values.Exec)
  if (!name || !command) return null
  return {
    id: String(sourcePath || "").split("/").pop() || name,
    name: name,
    command: command,
    icon: text(values.Icon),
    source: String(sourcePath || "")
  }
}

function normalizedEntry(entry) {
  if (!entry) return null
  var id = text(entry.id || entry.desktopId || entry.desktopFile)
  var name = text(entry.name || entry.displayName || id)
  var rawCommand = entry.execString || entry.exec || entry.command || ""
  var command = Array.isArray(rawCommand)
    ? rawCommand.map(function(part) { return shellQuote(part) }).join(" ")
    : cleanExec(rawCommand)
  if (!name || !command) return null
  return {
    value: id || name,
    label: name,
    description: text(entry.genericName || entry.comment),
    command: command,
    icon: text(entry.icon)
  }
}

function fuzzyScore(option, query) {
  var value = text(query).toLowerCase()
  if (!value) return 0
  var haystack = [option.label, option.description, option.value].join(" ").toLowerCase()
  var exact = haystack.indexOf(value)
  return exact < 0 ? -1 : (exact === 0 ? 1000 : 1000 - exact)
}

if (typeof module !== "undefined") {
  module.exports = {
    shellQuote: shellQuote,
    tokenizeExec: tokenizeExec,
    cleanExec: cleanExec,
    parseDesktopEntry: parseDesktopEntry,
    normalizedEntry: normalizedEntry,
    fuzzyScore: fuzzyScore
  }
}
