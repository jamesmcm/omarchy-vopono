// Compatibility helpers for vopono's CLI output.
//
// The plugin talks to vopono through its versioned JSON interfaces:
// status --json, providers --json and servers --json. The legacy
// tab-separated parsers are kept for read-only display of old builds and so
// the pure-JS layer stays testable from node.

var SINGLE_INSTANCE_BROWSERS = [
  "google-chrome", "google-chrome-stable", "chromium", "chromium-browser",
  "brave", "brave-browser", "firefox", "firefox-developer-edition",
  "firefox-bin", "librewolf", "vivaldi", "vivaldi-stable", "opera",
  "microsoft-edge", "microsoft-edge-stable"
]

// The widget depends on JSON interfaces and daemon behaviour introduced in
// this release; both the CLI and the daemon must be at least this version.
// Older builds are not supported.
var MINIMUM_VOPONO_VERSION = "1.0.1"

// Provider values are passed straight through: vopono parses --provider
// case-insensitively, so the lowercase ids reported by providers --json can
// be used verbatim on the command line.

// Canonical protocol names used by vopono exec --protocol.
var PROTOCOL_LABELS = {
  wireguard: { value: "Wireguard", label: "WireGuard" },
  amneziawg: { value: "AmneziaWG", label: "AmneziaWG" },
  openvpn: { value: "OpenVpn", label: "OpenVPN" },
  openconnect: { value: "OpenConnect", label: "OpenConnect" },
  openfortivpn: { value: "OpenFortiVpn", label: "OpenFortiVPN" },
  ssh: { value: "Ssh", label: "SSH" },
  warp: { value: "Warp", label: "Warp" }
}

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

// First dotted-numeric version embedded in a string ("vopono 1.0.1" →
// "1.0.1"); "" when the text holds none. `vopono --version` prefixes the
// binary name, so raw output must not be split on "." directly.
function semanticVersion(text) {
  var match = /\d+(?:\.\d+)+/.exec(trim(text))
  return match ? match[0] : ""
}

// Numeric dotted-version compare: -1 when a < b, 0 when equal, 1 when a > b.
// Non-numeric segments and missing segments count as 0.
function compareVersions(a, b) {
  var partsA = (semanticVersion(a) || trim(a)).split(".")
  var partsB = (semanticVersion(b) || trim(b)).split(".")
  var length = Math.max(partsA.length, partsB.length)
  for (var i = 0; i < length; i++) {
    var na = Math.round(numberValue(partsA[i], 0))
    var nb = Math.round(numberValue(partsB[i], 0))
    if (isNaN(na)) na = 0
    if (isNaN(nb)) nb = 0
    if (na < nb) return -1
    if (na > nb) return 1
  }
  return 0
}

function isVersionAtLeast(version, minimum) {
  // Validate the entire value before comparing. Extracting a numeric substring
  // would accept malformed versions and prereleases of the security floor.
  var pattern = /^(?:vopono(?:-cli)?\s+)?(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(?:\+[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?$/
  if (typeof version !== "string" || typeof minimum !== "string") return false
  var value = pattern.exec(trim(version))
  var floor = pattern.exec(trim(minimum))
  if (!value || !floor) return false
  return compareVersions(value.slice(1, 4).join("."), floor.slice(1, 4).join(".")) >= 0
}

// ---------------------------------------------------------------------------
// check --json and exec --json documents

// `vopono check <id> --json` → ConnectivityDocument. Returns null when the
// namespace could not be probed at all.
function parseCheckDocument(raw) {
  var parsed = parseJsonDocument(raw)
  if (!isObject(parsed) || !isObject(parsed.result)) return null
  var result = parsed.result

  var familyLatency = function(family) {
    if (!isObject(family)) return null
    return numberValue(family.latency_ms, -1) >= 0 ? numberValue(family.latency_ms, 0) : null
  }
  var dns = isObject(result.dns) ? result.dns : null
  return {
    id: String(result.id || ""),
    connected: result.connected === true,
    ipv4LatencyMs: familyLatency(result.ipv4),
    ipv6LatencyMs: familyLatency(result.ipv6),
    dnsOk: Boolean(dns && Array.isArray(dns.resolved_ips) && dns.resolved_ips.length > 0),
    dnsLatencyMs: dns ? familyLatency(dns) : null
  }
}

// First stdout line of `vopono exec --json` → launch report, null otherwise.
function parseLaunchReport(line) {
  var value = trim(line)
  if (value.charAt(0) !== "{") return null
  var parsed = parseJsonDocument(value)
  if (!isObject(parsed) || parsed.event !== "launched") return null
  var port = parsed.forwarded_port
  return {
    namespace: String(parsed.namespace || ""),
    pid: parsed.pid === undefined || parsed.pid === null ? null : Number(parsed.pid),
    forwardedPort: port === undefined || port === null ? "" : String(port)
  }
}

// ---------------------------------------------------------------------------
// Country flags

function countryFlag(code) {
  var value = trim(code).toLowerCase()
  if (!/^[a-z]{2}$/.test(value)) return ""
  var base = 0x1f1e6
  // Regional indicators sit outside the BMP; fromCharCode would truncate.
  return String.fromCodePoint(base + (value.charCodeAt(0) - 97))
    + String.fromCodePoint(base + (value.charCodeAt(1) - 97))
}

// ---------------------------------------------------------------------------
// Durations

function formatDuration(totalSeconds) {
  var seconds = Math.max(0, Math.round(numberValue(totalSeconds, 0)))
  if (seconds <= 0) return ""
  var days = Math.floor(seconds / 86400)
  var hours = Math.floor((seconds % 86400) / 3600)
  var minutes = Math.floor((seconds % 3600) / 60)
  var rest = seconds % 60
  var parts = []
  if (days > 0) parts.push(days + "d")
  if (hours > 0) parts.push(hours + "h")
  if (minutes > 0 && days === 0) parts.push(minutes + "m")
  if (rest > 0 && days === 0 && hours === 0) parts.push(rest + "s")
  if (parts.length === 0) parts.push("0s")
  return parts.join(" ")
}

// ---------------------------------------------------------------------------
// Legacy TSV parsing

function parseTable(raw) {
  var lines = cleanText(raw).split("\n")
  var header = null
  var rows = []

  for (var i = 0; i < lines.length; i++) {
    var line = lines[i]
    if (trim(line) === "") continue
    // Indented sub-rows (e.g. `  app <id>` under a namespace row) are details
    // of the previous row, not rows of their own.
    if (/^\s/.test(line)) continue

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
      applicationCount: Math.max(0, Math.round(numberValue(row.applications !== undefined ? row.applications : row.num_applications, 0))),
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

// ---------------------------------------------------------------------------
// JSON documents

function parseJsonDocument(raw) {
  try {
    return typeof raw === "string" ? JSON.parse(raw) : raw
  } catch (error) {
    return null
  }
}

function normalizeApplication(application) {
  if (typeof application === "string") {
    return { id: "", pid: null, command: application, uptime: "" }
  }
  if (!isObject(application)) return null
  var command = String(application.command || application.application
    || application.name || "")
  if (!command) return null
  return {
    id: String(application.id || ""),
    pid: application.pid === undefined ? null : application.pid,
    command: command,
    uptime: application.uptime_seconds !== undefined
      ? formatDuration(application.uptime_seconds)
      : String(application.uptime || application.uptime_text || "")
  }
}

function normalizeNamespace(namespace) {
  if (typeof namespace === "string") return null
  if (!isObject(namespace)) return null

  var applications = []
  var sourceApplications = Array.isArray(namespace.applications) ? namespace.applications : []
  for (var i = 0; i < sourceApplications.length; i++) {
    var application = normalizeApplication(sourceApplications[i])
    if (application && application.command) applications.push(application)
  }

  var server = isObject(namespace.server) ? namespace.server : {}
  var country = String(server.country_code || namespace.country_code || "")
  var uptime = namespace.uptime_seconds !== undefined
    ? formatDuration(namespace.uptime_seconds)
    : String(namespace.uptime || namespace.uptime_text || "")

  var forwarding = isObject(namespace.port_forwarding) ? namespace.port_forwarding : null
  var forwardedPorts = Array.isArray(namespace.forwarded_ports) ? namespace.forwarded_ports : []
  var openPorts = Array.isArray(namespace.open_ports) ? namespace.open_ports : []

  return {
    name: String(namespace.name || namespace.namespace || namespace.id || ""),
    provider: String(namespace.provider || "Unknown"),
    protocol: String(namespace.protocol || "Unknown"),
    server: String(server.id || namespace.server || namespace.location || ""),
    countryCode: country.toLowerCase(),
    country: String(server.country || namespace.country || ""),
    uptime: uptime,
    // Port forwarding state reported by the daemon (null when inactive).
    forwardPort: forwarding && forwarding.port !== undefined && forwarding.port !== null
      ? String(forwarding.port) : "",
    forwardedPorts: forwardedPorts.map(function(port) { return String(port) }),
    // Ports opened with --open-ports (e.g. AirVPN's user-chosen forwarding)
    // land here rather than in port_forwarding.
    openPorts: openPorts.map(function(port) { return String(port) }),
    applications: applications
  }
}

// status --json → { daemon: {...}, namespaces: [...] }. Never throws; an
// unreadable document yields a daemon-unavailable result.
function parseStatusDocument(raw) {
  var parsed = parseJsonDocument(raw)
  if (!isObject(parsed)) return { daemonAvailable: false, namespaces: [] }

  var source = Array.isArray(parsed.namespaces) ? parsed.namespaces
    : (Array.isArray(parsed.connections) ? parsed.connections : [])
  var namespaces = []
  for (var i = 0; i < source.length; i++) {
    var namespace = normalizeNamespace(source[i])
    if (namespace && namespace.name) namespaces.push(namespace)
  }

  var daemon = isObject(parsed.daemon) ? parsed.daemon : {}
  return {
    daemonAvailable: daemon.available === true,
    daemonVersion: typeof daemon.version === "string" ? daemon.version : "",
    daemonCompatible: daemon.compatible === true,
    namespaces: namespaces
  }
}

// Legacy merged-TSV path, still used when status --json is unavailable.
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
      server: "",
      countryCode: "",
      country: "",
      uptime: row.uptime,
      forwardPort: "",
      forwardedPorts: [],
      openPorts: [],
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
        server: "",
        countryCode: "",
        country: "",
        uptime: app.uptime,
        forwardPort: "",
        forwardedPorts: [],
        openPorts: [],
        applications: []
      }
      byName[app.namespace] = target
      result.push(target)
    }
    target.applications.push({
      id: "",
      pid: null,
      command: app.command,
      uptime: app.uptime
    })
  }

  result.sort(function(a, b) {
    return a.name.toLowerCase().localeCompare(b.name.toLowerCase())
  })
  return result
}

// providers --json → dropdown options for providers with synced configs.
// Warp is always offered (it needs no sync). Custom is appended by the UI.
function parseProviders(raw) {
  var parsed = parseJsonDocument(raw)
  var source = parsed && Array.isArray(parsed.providers) ? parsed.providers : []
  var result = []
  for (var i = 0; i < source.length; i++) {
    var entry = source[i]
    if (!isObject(entry)) continue
    var count = Math.max(0, Math.round(numberValue(entry.server_count, 0)))
    if (entry.configured !== true || count === 0) continue

    var id = String(entry.id || "").toLowerCase()
    if (!id) continue
    var protocols = []
    var sourceProtocols = Array.isArray(entry.protocols) ? entry.protocols : []
    for (var p = 0; p < sourceProtocols.length; p++) {
      var key = String(sourceProtocols[p] || "").toLowerCase()
      var known = PROTOCOL_LABELS[key]
      if (known && !protocols.some(function(option) { return option.value === known.value })) {
        protocols.push({ value: known.value, label: known.label })
      }
    }
    if (protocols.length === 0) continue

    result.push({
      value: id,
      label: String(entry.name || id),
      description: protocols.map(function(option) { return option.label }).join(" / ")
        + " · " + count + " configs",
      protocols: protocols,
      serverCount: count,
      lastSync: String(entry.last_sync || ""),
      portForwarding: entry.port_forwarding === true,
      portForwardingAutomatic: entry.port_forwarding_automatic === true,
      // Per-protocol forwarding availability (e.g. {openvpn: true}); absent
      // entries fall back to the coarse provider-level flag.
      forwardByProtocol: (function(source) {
        var map = {}
        if (isObject(source)) {
          for (var key in source) map[String(key).toLowerCase()] = source[key] === true
        }
        return map
      })(entry.port_forwarding_by_protocol)
    })
  }
  result.sort(function(a, b) { return a.label.localeCompare(b.label) })
  return result
}

function protocolLabel(value) {
  var known = PROTOCOL_LABELS[String(value || "").toLowerCase()]
  return known ? known.label : String(value || "")
}

// servers --json / legacy servers TSV → searchable dropdown options.
function parseServers(raw) {
  var parsed = parseJsonDocument(raw)

  // JSON document shape.
  if (parsed && Array.isArray(parsed.servers)) {
    var options = []
    var seenJson = {}
    for (var j = 0; j < parsed.servers.length; j++) {
      var entry = parsed.servers[j]
      if (!isObject(entry)) continue
      var id = String(entry.id || "").trim()
      if (!id || seenJson[id]) continue
      seenJson[id] = true
      var flag = countryFlag(entry.country_code)
      options.push({
        value: id,
        label: (flag ? flag + " " : "") + id,
        description: [entry.country, entry.hostname, protocolLabel(entry.protocol)]
          .filter(function(part) { return Boolean(String(part || "").trim()) })
          .join(" · "),
        countryCode: String(entry.country_code || "").toLowerCase(),
        country: String(entry.country || "")
      })
    }
    options.sort(function(a, b) {
      return a.label.toLowerCase().localeCompare(b.label.toLowerCase())
    })
    return options
  }

  // Legacy TSV shape.
  var rows = parseTable(raw)
  var result = []
  var seen = {}
  for (var i = 0; i < rows.length; i++) {
    var row = rows[i]
    var config = stripConfigExtension(row.config_file || row.server || row.id || "")
    if (!config || seen[config]) continue
    seen[config] = true
    var legacyFlag = countryFlag(row.country_code)
    result.push({
      value: config,
      label: (legacyFlag ? legacyFlag + " " : "") + config,
      description: [row.country, protocolLabel(row.protocol)]
        .filter(function(part) { return Boolean(part) }).join(" · "),
      countryCode: String(row.country_code || "").toLowerCase(),
      country: String(row.country || "")
    })
  }
  result.sort(function(a, b) {
    return a.label.toLowerCase().localeCompare(b.label.toLowerCase())
  })
  return result
}

function stripConfigExtension(value) {
  return trim(value).replace(/\.(conf|ovpn)$/i, "")
}

// ---------------------------------------------------------------------------
// Config-file protocol autodetection (mirrors vopono_core::util)

function detectConfigProtocol(content) {
  var text = cleanText(content)
  if (!text.trim()) return ""
  if (/(^|\n)\s*\[Interface\]/i.test(text)) {
    if (/\b(Jc|Jmin|Jmax|S1|S2|H1|H2|H3|H4)\s*=/i.test(text)) return "AmneziaWG"
    return "Wireguard"
  }
  if (/^client\b/m.test(text) || /^remote\s+\S+/m.test(text)
      || /^dev\s+\S+/m.test(text) || /^proto\s+\S+/m.test(text)
      || /<ca>/i.test(text)) {
    return "OpenVpn"
  }
  return ""
}

// ---------------------------------------------------------------------------
// Browser single-instance detection (mirrors vopono's list)

function browserComm(command) {
  var first = trim(command).split(/\s+/)[0] || ""
  var word = first.replace(/^["']|["']$/g, "")
  var base = word.slice(word.lastIndexOf("/") + 1).toLowerCase()
  if (SINGLE_INSTANCE_BROWSERS.indexOf(base) >= 0) return base
  return ""
}

function escapeRegExp(value) {
  return String(value).replace(/[.*+?^${}()|[\]\\]/g, "\\$&")
}

// Which single-instance browser product does a command line (or a pgrep args
// string) belong to? Longest name wins, so firefox-developer-edition is not
// mistaken for plain firefox even though both binaries are called "firefox".
// Distinct products (firefox vs its developer edition) use separate profiles
// and do NOT conflict with each other.
function browserProduct(text) {
  var value = trim(text)
  if (!value) return ""
  var names = SINGLE_INSTANCE_BROWSERS.slice().sort(function(a, b) {
    return b.length - a.length
  })
  for (var i = 0; i < names.length; i++) {
    var pattern = new RegExp("(^|[ /\"'])" + escapeRegExp(names[i]) + "([ /\"']|$)")
    if (pattern.test(value)) return names[i]
  }
  return ""
}

// ---------------------------------------------------------------------------
// Noise filtering

// Terminal launchers emit harmless Wayland/platform warnings on stderr even
// when they succeed; keep them out of user-facing error messages.
function filterWaylandNoise(text) {
  var lines = cleanText(text).split("\n")
  var kept = []
  var noise = /(^Qt[:.]|wayland|wl_[a-z]+|xdg_wm_base|qt\.qpa|libEGL|MESA)/i
  for (var i = 0; i < lines.length; i++) {
    var line = trim(lines[i])
    if (line === "") continue
    if (noise.test(line)) continue
    kept.push(line)
  }
  return kept.join("\n")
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
    SINGLE_INSTANCE_BROWSERS: SINGLE_INSTANCE_BROWSERS,
    MINIMUM_VOPONO_VERSION: MINIMUM_VOPONO_VERSION,
    cleanText: cleanText,
    parseTable: parseTable,
    parseNamespaces: parseNamespaces,
    parseApplications: parseApplications,
    parseStatusDocument: parseStatusDocument,
    parseStatusJson: function(raw) { return parseStatusDocument(raw).namespaces },
    mergeStatus: mergeStatus,
    parseProviders: parseProviders,
    parseServers: parseServers,
    parseServersTsv: function(raw) { return parseServers(raw) },
    stripConfigExtension: stripConfigExtension,
    detectConfigProtocol: detectConfigProtocol,
    browserComm: browserComm,
    browserProduct: browserProduct,
    filterWaylandNoise: filterWaylandNoise,
    countryFlag: countryFlag,
    formatDuration: formatDuration,
    protocolLabel: protocolLabel,
    compareVersions: compareVersions,
    semanticVersion: semanticVersion,
    isVersionAtLeast: isVersionAtLeast,
    parseCheckDocument: parseCheckDocument,
    parseLaunchReport: parseLaunchReport,
    commandLabel: commandLabel,
    booleanValue: booleanValue
  }
}
