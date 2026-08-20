// Compatibility helpers for vopono's tab-separated CLI output.
//
// The current vopono CLI exposes list and servers as TSV. The parser also
// accepts the structured shape proposed for a future frontend API so the QML
// service does not need to change when that API lands.

function cleanText(value) {
  return String(value === undefined || value === null ? "" : value)
    .replace(/\u001b\[[0-9;]*m/g, "")
    .replace(/\r/g, "")
}

function trim(value) {
  return cleanText(value).replace(/^\s+|\s+$/g, "")
}

function isObject(value) {
  return value !== null && typeof value === "object" && !Array.isArray(value)
}

function numberValue(value, fallback) {
  var result = Number(value)
  return isFinite(result) ? result : fallback
}

function parseTable(raw) {
  var lines = cleanText(raw).split("\n")
  var header = null
  var rows = []

  for (var i = 0; i < lines.length; i++) {
    var line = lines[i]
    if (trim(line) === "") continue

    var cells = line.split("\t")
    if (!header) {
      var first = trim(cells[0]).toLowerCase()
      if (first === "namespace" || first === "provider") {
        header = []
        for (var h = 0; h < cells.length; h++) header.push(trim(cells[h]).toLowerCase())
        continue
      }
      // Be liberal with future human-readable output that uses spaces for
      // the header. A row without a header is not useful to this parser.
      if (first === "vopono") continue
      continue
    }

    var row = {}
    for (var c = 0; c < header.length; c++) {
      row[header[c]] = trim(cells[c] === undefined ? "" : cells[c])
    }
    rows.push(row)
  }

  return rows
}

function parseNamespaces(raw) {
  var rows = parseTable(raw)
  var result = []
  for (var i = 0; i < rows.length; i++) {
    var row = rows[i]
    if (!row.namespace) continue
    result.push({
      name: row.namespace,
      provider: row.provider || "Unknown",
      protocol: row.protocol || "Unknown",
      applicationCount: Math.max(0, Math.round(numberValue(row.num_applications, 0))),
      uptime: row.uptime || ""
    })
  }
  return result
}

function parseApplications(raw) {
  var rows = parseTable(raw)
  var result = []
  for (var i = 0; i < rows.length; i++) {
    var row = rows[i]
    if (!row.namespace || !row.application) continue
    result.push({
      namespace: row.namespace,
      provider: row.provider || "Unknown",
      protocol: row.protocol || "Unknown",
      command: row.application,
      uptime: row.uptime || ""
    })
  }
  return result
}

function normalizeApplication(application) {
  if (typeof application === "string") {
    return { command: application, uptime: "" }
  }
  if (!isObject(application)) return null
  var result = {
    command: String(application.command || application.application || application.name || ""),
    uptime: String(application.uptime || application.uptime_text || "")
  }
  if (application.pid !== undefined) result.pid = application.pid
  return result
}

function normalizeNamespace(namespace) {
  if (!isObject(namespace)) return null
  var applications = []
  var sourceApplications = Array.isArray(namespace.applications) ? namespace.applications : []
  for (var i = 0; i < sourceApplications.length; i++) {
    var application = normalizeApplication(sourceApplications[i])
    if (application && application.command) applications.push(application)
  }

  return {
    name: String(namespace.name || namespace.namespace || ""),
    provider: String(namespace.provider || "Unknown"),
    protocol: String(namespace.protocol || "Unknown"),
    server: String(namespace.server || namespace.location || ""),
    uptime: String(namespace.uptime || namespace.uptime_text || ""),
    applications: applications
  }
}

function parseStatusJson(raw) {
  var parsed
  try {
    parsed = typeof raw === "string" ? JSON.parse(raw) : raw
  } catch (error) {
    return []
  }
  if (!isObject(parsed) && !Array.isArray(parsed)) return []
  var source = Array.isArray(parsed) ? parsed
    : (Array.isArray(parsed.namespaces) ? parsed.namespaces
      : (Array.isArray(parsed.connections) ? parsed.connections : []))
  var result = []
  for (var i = 0; i < source.length; i++) {
    var namespace = normalizeNamespace(source[i])
    if (namespace && namespace.name) result.push(namespace)
  }
  return result
}

function mergeStatus(namespaceRaw, applicationRaw) {
  var namespaceRows = parseNamespaces(namespaceRaw)
  var applicationRows = parseApplications(applicationRaw)
  var byName = {}
  var result = []

  for (var i = 0; i < namespaceRows.length; i++) {
    var row = namespaceRows[i]
    var namespace = {
      name: row.name,
      provider: row.provider,
      protocol: row.protocol,
      uptime: row.uptime,
      applications: []
    }
    byName[row.name] = namespace
    result.push(namespace)
  }

  for (var j = 0; j < applicationRows.length; j++) {
    var app = applicationRows[j]
    var target = byName[app.namespace]
    if (!target) {
      target = {
        name: app.namespace,
        provider: app.provider,
        protocol: app.protocol,
        uptime: app.uptime,
        applications: []
      }
      byName[app.namespace] = target
      result.push(target)
    }
    target.applications.push({
      command: app.command,
      uptime: app.uptime
    })
  }

  result.sort(function(a, b) {
    return a.name.toLowerCase().localeCompare(b.name.toLowerCase())
  })
  return result
}

function stripConfigExtension(value) {
  return trim(value).replace(/\.(conf|ovpn)$/i, "")
}

function parseServers(raw) {
  var rows = parseTable(raw)
  var result = []
  var seen = {}
  for (var i = 0; i < rows.length; i++) {
    var row = rows[i]
    var config = stripConfigExtension(row.config_file || row.server || "")
    if (!config || seen[config]) continue
    seen[config] = true
    result.push({
      value: config,
      label: config,
      description: row.protocol ? String(row.protocol) : ""
    })
  }
  result.sort(function(a, b) {
    return a.label.toLowerCase().localeCompare(b.label.toLowerCase())
  })
  return result
}

function commandLabel(command) {
  var value = trim(command)
  if (!value) return ""
  var parts = value.split(/\s+/)
  for (var i = 0; i < parts.length; i++) {
    if (parts[i].indexOf("=") > 0 && parts[i].indexOf("/") < 0) continue
    var word = parts[i].replace(/^["']|["']$/g, "")
    var slash = word.lastIndexOf("/")
    return slash >= 0 ? word.slice(slash + 1) : word
  }
  return parts[0]
}

function booleanValue(value, fallback) {
  if (value === true || value === false) return value
  var normalized = trim(value).toLowerCase()
  if (["true", "1", "yes", "on"].indexOf(normalized) >= 0) return true
  if (["false", "0", "no", "off"].indexOf(normalized) >= 0) return false
  return fallback
}

if (typeof module !== "undefined") {
  module.exports = {
    cleanText: cleanText,
    parseTable: parseTable,
    parseNamespaces: parseNamespaces,
    parseApplications: parseApplications,
    parseStatusJson: parseStatusJson,
    mergeStatus: mergeStatus,
    parseServers: parseServers,
    stripConfigExtension: stripConfigExtension,
    commandLabel: commandLabel,
    booleanValue: booleanValue
  }
}
