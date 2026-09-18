import QtQuick
import Quickshell
import Quickshell.Io
import "VoponoParser.js" as Parser

// The only object in the plugin that talks to vopono. The UI never constructs
// shell command strings; every Process receives an argv-style command array.
//
// Data sources are the versioned JSON interfaces: status --json,
// providers --json and servers --json. A legacy TSV path is kept for older
// vopono builds that predate status --json.
Item {
  id: root
  visible: false

  property var settings: ({})
  readonly property string home: Quickshell.env("HOME")
  readonly property string binary: String(root.setting("voponoBinary", "vopono"))
  readonly property string omarchyBinary: String(root.setting("omarchyBinary", "omarchy"))
  readonly property string daemonSocket: "/run/vopono.sock"
  readonly property string routeDirectory: root.home + "/.config/vopono"
  readonly property string routesPath: root.routeDirectory + "/omarchy.json"

  property bool installed: false
  property string installedVersion: ""
  property bool versionChecked: false
  property bool legacyStatusFallbackUsed: false
  property bool daemonAvailable: false
  property string daemonVersion: ""
  property bool daemonCompatible: false
  property bool launching: false
  // True while a `vopono sync` terminal is out there and we are waiting for
  // new configs to show up in the provider report.
  property bool awaitingSync: false
  property string syncBaselineSignature: ""
  // True while an `omarchy update aur pkgs` terminal (version-floor update)
  // is out there.
  property bool awaitingUpdate: false
  property string earlyConnectivityTarget: ""
  property string lastError: ""
  property string statusError: ""
  property string serverError: ""

  property var namespaces: []
  property var providers: []
  property var routes: []
  property var servers: []
  property string serverProvider: ""
  property string serverProtocol: ""
  property bool serversLoading: false
  property int serverRequestSerial: 0

  property bool hasWireguardTools: true
  property bool hasOpenVpn: true
  property bool depsChecked: false

  property string customConfigPath: ""
  property string customConfigProtocol: ""
  property bool pickingCustomConfig: false

  // Namespace health via `vopono check <id> --json` (daemon-forwarded).
  readonly property bool connectivityEnabled: Parser.booleanValue(root.setting("enableConnectivityCheck", true), true)
  readonly property int connectivityIntervalSec: Math.max(10, Number(root.setting("connectivityIntervalSec", 30)))
  // namespace id → { connected: bool, latencyMs: number|null, failures: int }
  property var namespaceHealth: ({})
  property var connectivityQueue: []
  property string connectivityTarget: ""
  property bool connectivityChecking: false

  property bool routeDirectoryReady: false
  property string pendingRoutesText: ""
  // Report from `exec --json` for the most recent launch (namespace, PID,
  // and — for automatic providers — the port vopono obtained). Null until a
  // report arrives; replaced by each subsequent launch.
  property var lastLaunchReport: null
  property string legacyNamespaceOutput: ""
  property string legacyApplicationOutput: ""
  property int pendingLegacyParts: 0
  property var launchJobs: []

  readonly property var customProviderOption: {
    return {
      value: "Custom",
      label: "Custom config…",
      description: "Pick a WireGuard or OpenVPN config file",
      protocols: [
        { value: "Wireguard", label: "WireGuard" },
        { value: "OpenVpn", label: "OpenVPN" }
      ]
    }
  }

  // Only synced providers (+ Custom). protocols come from the provider report.
  readonly property var providerOptions: {
    var result = []
    for (var i = 0; i < root.providers.length; i++) {
      result.push({
        value: root.providers[i].value,
        label: root.providers[i].label,
        description: root.providers[i].description
      })
    }
    result.push(root.customProviderOption)
    return result
  }

  // Case-insensitive so legacy favourites ("AirVPN") and report values
  // ("airvpn") resolve identically — the forwarding flag choice below
  // depends on this lookup being robust to casing.
  function providerEntry(value) {
    var wanted = String(value || "").trim().toLowerCase()
    if (wanted === "") return null
    for (var i = 0; i < root.providers.length; i++) {
      if (root.providers[i].value.toLowerCase() === wanted) return root.providers[i]
    }
    return null
  }

  // Display name for a provider value, matched case-insensitively against
  // the provider report ("airvpn" → "AirVPN"). Falls back to the input.
  function canonicalProviderName(value) {
    var wanted = String(value || "").trim().toLowerCase()
    if (wanted === "" || wanted === "custom") return String(value || "")
    for (var i = 0; i < root.providers.length; i++) {
      if (root.providers[i].value.toLowerCase() === wanted) return root.providers[i].label
    }
    return String(value || "")
  }

  // Canonical form used for state/storage: the provider report's value id,
  // matched case-insensitively so legacy favourites stored as "AirVPN" or
  // "airvpn" both resolve to the same entry (and keep pickers/toggles live).
  function canonicalProviderValue(value) {
    var wanted = String(value || "").trim().toLowerCase()
    if (wanted === "" || wanted === "custom") return String(value || "")
    for (var i = 0; i < root.providers.length; i++) {
      if (root.providers[i].value.toLowerCase() === wanted) return root.providers[i].value
    }
    return String(value || "")
  }

  // Signature of the synced-provider report, used to notice when a running
  // `vopono sync` has produced new configs.
  function providersSignature() {
    var parts = []
    for (var i = 0; i < root.providers.length; i++) {
      parts.push(root.providers[i].value + ":" + root.providers[i].serverCount)
    }
    return parts.join(",")
  }

  function protocolOptions(provider) {
    var entry = root.providerEntry(provider)
    if (entry) return entry.protocols
    if (String(provider) === "Custom") return root.customProviderOption.protocols
    if (String(provider) === "Warp") {
      return [{ value: "Warp", label: "Warp", description: "Cloudflare Warp" }]
    }
    return []
  }

  function protocolCliValue(protocol) {
    var value = String(protocol || "")
    var map = { "Wireguard": "wireguard", "AmneziaWG": "amneziawg", "OpenVpn": "openvpn", "Warp": "warp" }
    return map[value] !== undefined ? map[value] : value.toLowerCase()
  }

  function requiresServer(provider, protocol) {
    var value = String(provider || "")
    if (value === "Custom") return false
    if (value === "Warp") return false
    return String(protocol || "") !== ""
  }

  function usesWireguard(provider, protocol) {
    var value = String(protocol || "")
    return value === "Wireguard" || value === "AmneziaWG"
  }

  function usesOpenVpn(provider, protocol) {
    return String(protocol || "") === "OpenVpn"
  }

  // Version floor: the widget depends on JSON interfaces and daemon behaviour
  // from vopono 1.0.1 — both the CLI and the privileged daemon must be at
  // least this version; older builds are not supported.
  readonly property string minimumVersion: Parser.MINIMUM_VOPONO_VERSION
  readonly property bool cliTooOld: root.installed && root.installedVersion !== ""
    && !Parser.isVersionAtLeast(root.installedVersion, root.minimumVersion)
  // Daemon and CLI run the same binary, so their versions should match; a
  // difference means the systemd daemon is still running a pre-update build
  // and needs a restart to pick up the new one.
  readonly property bool daemonVersionMismatch: root.daemonAvailable
    && root.daemonVersion !== "" && root.installedVersion !== ""
    && Parser.compareVersions(root.daemonVersion, root.installedVersion) !== 0
  readonly property string versionProblem: {
    if (!root.installed) return ""
    if (root.cliTooOld) return "Vopono " + root.minimumVersion + "+ is required (found "
      + root.installedVersion + ")."
    if (root.daemonAvailable && !Parser.isVersionAtLeast(root.daemonVersion, root.minimumVersion))
      return "A verified vopono daemon version of " + root.minimumVersion
        + "+ is required. Update and restart it with: sudo systemctl restart vopono"
    if (root.daemonAvailable && !root.daemonCompatible) return "The running vopono daemon is"
      + " incompatible with this client. Restart it with: sudo systemctl restart vopono"
    return ""
  }
  // Warning for CLI/daemon version drift. Suppressed while the CLI itself is
  // outdated — updating comes first, and restarting an old daemon is pointless.
  readonly property string daemonMismatchProblem: {
    if (root.cliTooOld || !root.daemonVersionMismatch) return ""
    if (Parser.compareVersions(root.daemonVersion, root.minimumVersion) < 0) {
      return "The running vopono daemon is outdated (" + root.daemonVersion + "); "
        + root.minimumVersion + "+ is required. Restart the daemon to pick up the update."
    }
    return "The vopono daemon (" + root.daemonVersion + ") and CLI ("
      + root.installedVersion + ") versions differ. Restart the daemon so they match."
  }

  readonly property string dependencyProblem: {
    if (!root.installed) return ""
    var needsWireguard = false
    var needsOpenVpn = false
    for (var i = 0; i < root.namespaces.length; i++) {
      var protocol = String(root.namespaces[i].protocol || "").toLowerCase()
      if (protocol === "wireguard" || protocol === "amneziawg") needsWireguard = true
      if (protocol === "openvpn") needsOpenVpn = true
    }
    if (needsWireguard && !root.hasWireguardTools) return "wireguard-tools is not installed"
    if (needsOpenVpn && !root.hasOpenVpn) return "openvpn is not installed"
    return ""
  }

  readonly property bool ready: root.daemonOperationGate() === ""
  readonly property int activeCount: root.namespaces.length
  // Overall widget health. Named "health" because Item already has a state
  // property.
  // Namespaces failing the connectivity check repeatedly (>= 2 probes).
  readonly property var unhealthyNamespaces: {
    var result = []
    for (var i = 0; i < root.namespaces.length; i++) {
      var id = root.namespaces[i].name
      var health = root.namespaceHealth[id]
      if (health && health.failures >= 2) result.push(root.namespaces[i])
    }
    return result
  }

  readonly property string connectivityProblem: {
    if (root.unhealthyNamespaces.length === 0) return ""
    var ids = []
    for (var i = 0; i < root.unhealthyNamespaces.length; i++) {
      ids.push(root.unhealthyNamespaces[i].name)
    }
    return "No connectivity through namespace " + ids.join(", ")
      + ". Check journalctl -u vopono and your firewall rules."
  }

  readonly property string health: {
    if (!root.installed) return "missing"
    if (root.versionProblem !== "") return "outdated"
    if (root.daemonMismatchProblem !== "") return "mismatch"
    if (root.connectivityProblem !== "") return "unhealthy"
    if (root.dependencyProblem !== "") return "dependencies"
    if (root.lastError !== "" || root.statusError !== "") return "error"
    if (!root.daemonAvailable) return "daemon"
    return root.activeCount > 0 ? "active" : "inactive"
  }

  // Background refreshes stay silent; only real states reach the label.
  readonly property string stateText: {
    if (root.health === "missing") return "Vopono not installed"
    if (root.health === "outdated") return "Update vopono"
    if (root.health === "mismatch") return "Restart daemon"
    if (root.health === "unhealthy") return "Connectivity issues"
    if (root.health === "dependencies") return root.dependencyProblem
    if (root.health === "daemon") return "Daemon unavailable"
    if (root.health === "error") return "Needs attention"
    return root.health === "active" ? "Active" : "Ready"
  }

  readonly property string errorText: root.lastError !== "" ? root.lastError
    : (root.statusError !== "" ? root.statusError : root.serverError)

  function setting(name, fallback) {
    var value = root.settings ? root.settings[name] : undefined
    return value === undefined || value === null ? fallback : value
  }

  function dismissErrors() {
    root.lastError = ""
    root.statusError = ""
    root.serverError = ""
    root.connectivityFailuresDismissed()
    root.refresh()
  }

  function connectivityFailuresDismissed() {
    var next = {}
    for (var id in root.namespaceHealth) {
      var entry = root.namespaceHealth[id]
      // Keep the latest verdict but forget the failure streak so a single
      // bad probe does not keep the error state alive after a dismiss.
      next[id] = {
        connected: entry.connected,
        latencyMs: entry.latencyMs,
        failures: entry.connected ? 0 : Math.min(entry.failures, 1)
      }
    }
    root.namespaceHealth = next
  }

  // ------------------------------------------------------------------ probes

  function startProbeProcesses() {
    if (!root.versionChecked && !versionProbe.running) versionProbe.running = true
    if (!depsChecked && !wireguardDepProbe.running && !openvpnDepProbe.running) {
      wireguardDepProbe.running = true
      openvpnDepProbe.running = true
    }
  }

  function refresh() {
    root.startProbeProcesses()
    root.refreshProviders()
    root.refreshStatus()
  }

  function refreshProviders() {
    if (!root.installed || providersProcess.running) return
    providersProcess.running = true
  }

  function finishProviders(exitCode) {
    if (exitCode !== 0) return
    root.providers = Parser.parseProviders(providersOutput.text)

    // With display names available, canonicalise provider casing on saved
    // favourites (older entries may hold lowercase ids).
    root.recanonicalizeRoutes()

    // A `vopono sync` is running: the moment new configs show up in the
    // provider report (stamp watch or a routine poll) we finish the wait.
    if (root.awaitingSync && root.providersSignature() !== root.syncBaselineSignature) {
      root.finishSync()
    }
  }

  function recanonicalizeRoutes() {
    var next = []
    var changed = false
    for (var i = 0; i < root.routes.length; i++) {
      var normalized = root.normalizeRoute(root.routes[i])
      if (!normalized) { changed = true; continue }
      var before = JSON.stringify(root.routes[i])
      var after = JSON.stringify(normalized)
      if (before !== after) changed = true
      next.push(normalized)
    }
    if (changed) {
      root.routes = next
      root.saveRoutes()
    }
  }

  function refreshStatus() {
    root.startProbeProcesses()
    if (!root.versionChecked) return
    if (!root.installed) {
      root.namespaces = []
      root.daemonAvailable = false
      return
    }
    if (statusProcess.running || namespaceProcess.running || applicationProcess.running) return
    if (root.legacyStatusFallbackUsed) {
      root.pendingLegacyParts = 2
      root.legacyNamespaceOutput = ""
      root.legacyApplicationOutput = ""
      namespaceProcess.running = true
      applicationProcess.running = true
      return
    }
    statusProcess.running = true
  }

  function applyStatus(document_) {
    root.namespaces = document_.namespaces
    root.daemonAvailable = document_.daemonAvailable
    root.daemonVersion = document_.daemonVersion || ""
    root.daemonCompatible = document_.daemonCompatible === true
    root.statusError = ""
  }

  function finishStatus(exitCode) {
    var document_ = Parser.parseStatusDocument(statusOutput.text)
    var usable = exitCode === 0 && statusOutput.text.trim().charAt(0) === "{"
    if (usable) {
      root.applyStatus(document_)
      return
    }
    // A failed status probe invalidates any previously trusted daemon version.
    root.daemonVersion = ""
    root.daemonCompatible = false
    // Older vopono without status --json: TSV lists are display-only.
    if (!root.legacyStatusFallbackUsed) {
      root.legacyStatusFallbackUsed = true
      if (!daemonSocketProbe.running) daemonSocketProbe.running = true
      root.refreshStatus()
      return
    }
    var details = String(statusErrorOutput.text || "").trim()
    root.statusError = details !== "" ? details : "Could not read vopono status."
    root.namespaces = []
    root.daemonAvailable = false
  }

  function legacyPartFinished(kind, exitCode) {
    if (kind === "namespaces") {
      root.namespaceErrorText = exitCode !== 0
        ? String(namespaceErrorOutput.text || "").trim() : ""
    }
    root.pendingLegacyParts = Math.max(0, root.pendingLegacyParts - 1)
    if (root.pendingLegacyParts !== 0) return

    if (root.namespaceErrorText !== "") {
      root.statusError = root.namespaceErrorText
      return
    }
    root.namespaces = Parser.mergeStatus(root.legacyNamespaceOutput, root.legacyApplicationOutput)
    if (root.statusError.indexOf("unrecognized") === -1) root.statusError = ""
  }

  property string namespaceErrorText: ""

  function refreshServers(provider, protocol) {
    var requestedProvider = String(provider || "")
    var requestedProtocol = String(protocol || "")
    var requestSerial = ++root.serverRequestSerial
    root.serverProvider = requestedProvider
    root.serverProtocol = requestedProtocol
    root.serverError = ""
    root.servers = []

    if (!root.requiresServer(requestedProvider, requestedProtocol)) {
      root.serversLoading = false
      return
    }
    if (requestedProvider === "" || requestedProtocol === "") {
      root.serversLoading = false
      return
    }
    if (!root.installed) {
      root.serversLoading = false
      return
    }
    if (serversProcess.running) return

    root.serversLoading = true
    serversProcess.requestSerial = requestSerial
    serversProcess.command = [
      root.binary,
      "servers",
      requestedProvider,
      "--protocol",
      root.protocolCliValue(requestedProtocol),
      "--json"
    ]
    serversProcess.running = true
  }

  function finishServers(exitCode) {
    if (serversProcess.requestSerial !== root.serverRequestSerial) {
      root.serversLoading = false
      Qt.callLater(function() {
        root.refreshServers(root.serverProvider, root.serverProtocol)
      })
      return
    }
    root.serversLoading = false
    if (exitCode !== 0) {
      var details = String(serverErrorOutput.text || "").trim()
      root.serverError = details !== ""
        ? details.replace(/^Error:\s*/, "")
        : "No synced server configs were found."
      return
    }
    root.servers = Parser.parseServers(serverOutput.text)
    if (root.servers.length === 0) root.serverError = "No synced server configs were found."
  }

  // ------------------------------------------------------------- dependencies

  function daemonOperationGate() {
    if (!root.installed) return "Vopono is not installed or not on PATH."
    if (root.cliTooOld) {
      return "Vopono " + root.minimumVersion + "+ is required (found CLI "
        + root.installedVersion + "). Use Click to update first."
    }
    if (!root.daemonAvailable) {
      return "The vopono daemon isn't running — it is the main way to launch"
        + " applications through vopono. Enable it with: sudo systemctl enable --now vopono"
    }
    if (!Parser.isVersionAtLeast(root.daemonVersion, root.minimumVersion)) {
      return "Cannot verify a supported vopono daemon (" + root.minimumVersion
        + "+ required). Update and restart it with: sudo systemctl restart vopono"
    }
    if (!root.daemonCompatible) {
      return "The running vopono daemon is incompatible with this client."
        + " Restart it with: sudo systemctl restart vopono"
    }
    if (root.daemonMismatchProblem !== "") {
      return "The vopono daemon (" + root.daemonVersion + ") doesn't match the CLI ("
        + root.installedVersion + "). Restart it with: sudo systemctl restart vopono"
    }
    return ""
  }

  function dependencyGate(provider, protocol) {
    var gate = root.daemonOperationGate()
    if (gate !== "") return gate
    if (root.usesWireguard(provider, protocol) && !root.hasWireguardTools) {
      return "wireguard-tools is required for WireGuard tunnels. Install it with: sudo pacman -S wireguard-tools"
    }
    if (root.usesOpenVpn(provider, protocol) && !root.hasOpenVpn) {
      return "openvpn is required for OpenVPN tunnels. Install it with: sudo pacman -S openvpn"
    }
    return ""
  }

  // ------------------------------------------------------------ browser guard

  // Blocks browsers that are already running on the host: vopono would only
  // warn while the app silently rejoined the existing (non-VPN) process.
  // Identity is per product (firefox vs firefox-developer-edition do not
  // conflict — they run separate profiles), matched against full process
  // command lines rather than the shared "firefox" comm name.
  function checkBrowserBeforeLaunch(comm, product, callback) {
    root.browserCheckProduct = product
    root.browserCheckQueue = [comm]
    if (comm.length > 15) root.browserCheckQueue.push(comm.slice(0, 15))
    root.browserCheckCallback = callback
    root.nextBrowserCheck()
  }

  function nextBrowserCheck() {
    if (root.browserCheckQueue.length === 0) {
      var callback = root.browserCheckCallback
      root.browserCheckCallback = null
      if (callback) callback(null)
      return
    }
    var comm = root.browserCheckQueue.shift()
    browserCheckProcess.command = ["pgrep", "-a", "-x", comm]
    browserCheckProcess.running = true
  }

  property var browserCheckQueue: []
  property var browserCheckCallback: null
  property string browserCheckProduct: ""

  function finishBrowserCheck() {
    var text = String(browserCheckOutput.text || "").trim()
    if (text !== "") {
      var lines = text.split("\n")
      var conflicts = []
      for (var i = 0; i < lines.length; i++) {
        var line = String(lines[i]).trim()
        if (line === "") continue
        // pgrep -a prints "<pid> <full command line>".
        var separator = line.indexOf(" ")
        if (separator <= 0) continue
        var args = line.slice(separator + 1)
        if (Parser.browserProduct(args) === root.browserCheckProduct) {
          conflicts.push(line.slice(0, separator))
        }
      }
      if (conflicts.length > 0) {
        var callback = root.browserCheckCallback
        root.browserCheckCallback = null
        if (callback) {
          callback({
            product: root.browserCheckProduct,
            outsidePids: conflicts,
            totalPids: lines.length
          })
        }
        return
      }
    }
    root.nextBrowserCheck()
  }

  // ------------------------------------------------------------------- launch

  // spec: { command, label, provider, protocol, server, customConfig,
  //         forwardingEnabled, forwardPort }
  function launch(spec) {
    spec = spec || {}
    var commandText = String(spec.command || "").trim()
    var providerText = String(spec.provider || "").trim()
    var serverText = String(spec.server || "").trim()
    var configPath = String(spec.customConfig || root.customConfigPath || "").trim()
    var forwardingEnabled = spec.forwardingEnabled === true
    var forwardPort = Math.round(Number(spec.forwardPort || 0))
    // Custom configs may not have a detected protocol; fall back to the
    // detection result so dependency checks still apply.
    var protocolText = String(spec.protocol || "").trim()
    if (providerText === "Custom" && !protocolText) {
      protocolText = String(root.customConfigProtocol || "").trim()
    }

    if (!commandText) {
      root.lastError = "Choose an application or enter a custom command."
      return false
    }
    var gate = root.dependencyGate(providerText, protocolText)
    if (gate !== "") {
      root.lastError = gate
      return false
    }
    if (providerText === "") {
      root.lastError = "Choose a provider."
      return false
    }
    if (providerText === "Custom") {
      if (!configPath) {
        root.lastError = "Choose a custom config file first."
        return false
      }
    } else if (root.requiresServer(providerText, protocolText) && !serverText) {
      root.lastError = "Choose a synced server."
      return false
    }
    if (forwardingEnabled && !forwardPort && !root.providerPortForwardingAutomatic(providerText)) {
      root.lastError = "Enter the port to forward."
      return false
    }

    var comm = Parser.browserComm(commandText)
    if (comm !== "") {
      var product = Parser.browserProduct(commandText)
      root.checkBrowserBeforeLaunch(comm, product, function(detection) {
        if (detection) {
          if (detection.outsidePids.length > 0) {
            root.lastError = "Cannot launch " + product + ": it is already running outside the VPN"
              + " (PID " + detection.outsidePids.join(", ") + "). The window would rejoin that process"
              + " instead of using the tunnel. Close it first or choose a different browser."
          } else {
            root.lastError = "Cannot launch " + product + ": it is already running through another"
              + " vopono namespace. The new window would rejoin that process."
          }
          return
        }
        root.startLaunchJob(commandText, spec.label, providerText, protocolText,
          serverText, configPath, forwardingEnabled, forwardPort)
      })
      return true
    }

    return root.startLaunchJob(commandText, spec.label, providerText, protocolText,
      serverText, configPath, forwardingEnabled, forwardPort)
  }

  function providerPortForwardingAutomatic(providerValue) {
    var entry = root.providerEntry(providerValue)
    return Boolean(entry && entry.portForwardingAutomatic)
  }

  function startLaunchJob(commandText, appLabel, providerText, protocolText,
                          serverText, configPath, forwardingEnabled, forwardPort) {
    // Browser detection is asynchronous; revalidate at the actual dispatch.
    var gate = root.dependencyGate(providerText, protocolText)
    if (gate !== "") {
      root.lastError = gate
      return false
    }
    var command = [root.binary, "exec"]
    if (providerText === "Custom") {
      command.push("--custom", configPath)
      if (protocolText) command.push("--protocol", root.protocolCliValue(protocolText))
    } else {
      command.push("--provider", providerText)
      if (protocolText) command.push("--protocol", root.protocolCliValue(protocolText))
      if (serverText) command.push("--server", serverText)
    }
    // Port forwarding comes in two shapes: providers that manage the port
    // themselves (PIA, AzireVPN…) take --port-forwarding; others (AirVPN)
    // need the user's port opened via --open-ports.
    if (forwardingEnabled) {
      if (!root.providerPortForwardingAutomatic(providerText)) {
        command.push("--open-ports", String(forwardPort))
      } else {
        command.push("--port-forwarding")
      }
    }
    // Ask for a machine-readable launch report (namespace, PID, forwarded
    // port) as the first stdout line so we can bind the launch immediately.
    if (root.installed && Parser.isVersionAtLeast(root.installedVersion, root.minimumVersion)) {
      command.push("--json")
    }
    command.push(commandText)

    var job = launchJobComponent.createObject(root, {
      appLabel: String(appLabel || Parser.commandLabel(commandText) || "application"),
      command: command
    })
    if (!job) {
      root.lastError = "Could not start the vopono process."
      return false
    }
    root.launchJobs = root.launchJobs.concat([job])
    root.launching = true
    root.lastError = ""
    root.lastLaunchReport = null
    job.running = true
    return true
  }

  function providerForwardingFor(providerValue, protocolValue) {
    var entry = root.providerEntry(providerValue)
    if (!entry) return false
    var map = entry.forwardByProtocol
    if (map) {
      var key = String(protocolValue || "").toLowerCase()
      if (map[key] !== undefined) return map[key]
    }
    return entry.portForwarding === true
  }

  function launchRoute(route) {
    if (!route) return false
    return root.launch({
      command: route.command,
      label: route.name,
      provider: route.provider,
      protocol: route.protocol,
      server: route.server,
      customConfig: route.customConfig,
      forwardingEnabled: route.forwardingEnabled === true,
      forwardPort: route.forwardPort || 0
    })
  }

  function launchJobStarted(job) {
    root.launching = false
    root.lastError = ""
    Qt.callLater(root.refreshStatus)
  }

  function launchJobFinished(job, exitCode) {
    if (exitCode !== 0) {
      var details = String(job.errorText || "").trim()
      root.lastError = "Failed to launch " + job.appLabel
        + (details !== "" ? ": " + details : " (vopono exited " + exitCode + ")")
    }
    root.launching = false
    var remaining = []
    for (var i = 0; i < root.launchJobs.length; i++) {
      if (root.launchJobs[i] !== job) remaining.push(root.launchJobs[i])
    }
    root.launchJobs = remaining
    Qt.callLater(function() {
      if (job) job.destroy()
      root.refreshStatus()
    })
  }

  // First line of `vopono exec --json` output: the launch report binding the
  // new application to its namespace, PID, and forwarded port. Everything
  // after it is the application's own stdout and is ignored.
  function handleLaunchOutput(job, line) {
    if (job.reportSeen) return
    var report = Parser.parseLaunchReport(line)
    if (!report || !report.namespace) return
    job.reportSeen = true
    root.lastLaunchReport = {
      appLabel: job.appLabel,
      namespace: report.namespace,
      pid: report.pid,
      forwardedPort: report.forwardedPort
    }
    Qt.callLater(root.refreshStatus)
    root.scheduleEarlyConnectivityCheck(report.namespace)
  }

  // --------------------------------------------------------------------- sync

  // Sync always runs plain `vopono sync`: its interactive TUI is where new
  // providers are chosen, so restricting it to a pre-selected provider would
  // make first-time setup impossible from the widget. Completion is detected
  // through vopono's `~/.config/vopono/.last-sync` stamp file, which the
  // syncStampWatch FileView below observes.
  function sync() {
    if (syncTerminalProcess.running || root.awaitingSync) return false
    if (!root.installed) {
      root.lastError = "Vopono is not installed or not on PATH."
      return false
    }

    root.syncBaselineSignature = root.providersSignature()
    root.awaitingSync = true
    root.lastError = ""
    syncTerminalProcess.command = [
      root.omarchyLaunchFloatingTerminal(),
      "vopono sync"
    ]
    syncTerminalProcess.running = true
    // Safety net in case the terminal is closed without a successful sync:
    // the stamp watch and the signature diff are the real signals.
    awaitSyncTimeoutTimer.restart()
    return true
  }

  function finishSync() {
    if (!root.awaitingSync) return
    root.awaitingSync = false
    root.refreshProviders()
    Qt.callLater(function() {
      root.refreshServers(root.serverProvider, root.serverProtocol)
    })
  }

  function omarchyLaunchFloatingTerminal() {
    return "omarchy-launch-floating-terminal-with-presentation"
  }

  // ------------------------------------------------------------------- update

  // The CLI is below the widget's version floor: run Omarchy's package update
  // in a floating terminal (same pattern as sync). When the terminal closes,
  // the version probe runs again — if vopono changed, the daemon usually needs
  // a restart and the panel will offer one.
  function updateVopono() {
    if (updateTerminalProcess.running || root.awaitingUpdate) return false
    if (!root.installed) return false
    root.awaitingUpdate = true
    root.lastError = ""
    updateTerminalProcess.command = [
      root.omarchyLaunchFloatingTerminal(),
      "omarchy update aur pkgs"
    ]
    updateTerminalProcess.running = true
    return true
  }

  function finishUpdate() {
    root.awaitingUpdate = false
    // Force a fresh `vopono --version` probe; the updater may have swapped
    // the binary underneath us.
    root.versionChecked = false
    root.refresh()
  }

  // ------------------------------------------------------------------- daemon

  // The daemon (systemd unit "vopono") is running a different build than the
  // CLI: a restart makes it pick up the freshly updated binary. sudo may need
  // a password prompt, so reuse the floating terminal.
  function restartDaemon() {
    if (daemonRestartProcess.running) return false
    if (!root.installed) return false
    root.daemonVersion = ""
    root.daemonCompatible = false
    root.lastError = ""
    daemonRestartProcess.command = [
      root.omarchyLaunchFloatingTerminal(),
      "sudo systemctl restart vopono"
    ]
    daemonRestartProcess.running = true
    return true
  }

  function finishDaemonRestart() {
    root.legacyStatusFallbackUsed = false
    // systemd takes a moment to swap the daemon; re-probe shortly after.
    daemonRestartRecheckTimer.restart()
  }

  // ----------------------------------------------------------- custom configs

  function chooseCustomConfig() {
    if (filePickProcess.running) return
    root.pickingCustomConfig = true
    filePickProcess.command = [
      root.omarchyBinary,
      "file",
      "select",
      "--title",
      "Choose VPN config file",
      "--extensions",
      "conf ovpn"
    ]
    filePickProcess.running = true
  }

  function finishFilePick(exitCode) {
    root.pickingCustomConfig = false
    var picked = String(filePickOutput.text || "").trim().split("\n")[0] || ""
    // Empty output means the dialog was closed without a choice —
    // `omarchy file select` exits 1 for that ("nothing picked"), which is a
    // normal cancel, not an error. Any other non-zero exit is a real fault.
    if (picked === "") {
      if (exitCode !== 0 && exitCode !== 1) {
        var details = String(filePickErrorOutput.text || "").trim()
        root.lastError = "Could not open the file picker"
          + (details !== "" ? ": " + details : ".")
      }
      return
    }
    root.customConfigPath = picked
    root.customConfigProtocol = ""
    if (!readConfigProcess.running) {
      readConfigProcess.command = ["cat", picked]
      readConfigProcess.running = true
    }
  }

  function finishConfigRead(exitCode) {
    if (root.customConfigPath === "") return
    var detected = Parser.detectConfigProtocol(readConfigOutput.text)
    root.customConfigProtocol = detected
    if (detected === "") {
      root.serverError = "Could not detect the VPN protocol for "
        + Parser.commandLabel(root.customConfigPath) + ". vopono will try to autodetect it on launch."
    }
  }

  // ---------------------------------------------------------------- favourites

  function normalizeRoute(route) {
    if (!route || typeof route !== "object") return null
    var command = String(route.command || "").trim()
    // Store the canonical provider value (lowercase report id) so legacy
    // favourites saved as "AirVPN" or "airvpn" behave identically; display
    // names come from canonicalProviderName at render time.
    var provider = root.canonicalProviderValue(String(route.provider || "").trim())
    var protocol = String(route.protocol || "").trim()
    var server = String(route.server || "").trim()
    var customConfig = String(route.customConfig || "").trim()
    if (!command || !provider || (provider !== "Custom" && !protocol)) return null
    if (provider === "Custom" && !customConfig) return null
    var flag = Parser.countryFlag(route.countryCode)
    var name = String(route.name || "")
    if (name === "") {
      name = Parser.commandLabel(command)
      if (server) name += " · " + server
    }
    if (flag !== "" && name.indexOf(flag) !== 0) name = flag + " " + name
    return {
      name: name,
      desktopId: String(route.desktopId || ""),
      command: command,
      provider: provider,
      protocol: protocol,
      server: server,
      customConfig: customConfig,
      forwardingEnabled: route.forwardingEnabled === true,
      forwardPort: Math.round(Number(route.forwardPort || 0)) || 0,
      countryCode: String(route.countryCode || "").toLowerCase(),
      country: String(route.country || "")
    }
  }

  function loadRoutes(raw) {
    var parsed = null
    try {
      parsed = JSON.parse(String(raw || ""))
    } catch (error) {
      parsed = null
    }
    var source = Array.isArray(parsed) ? parsed
      : (parsed && Array.isArray(parsed.routes) ? parsed.routes
        : (parsed && Array.isArray(parsed.favourites) ? parsed.favourites : []))
    var next = []
    for (var i = 0; i < source.length; i++) {
      var route = root.normalizeRoute(source[i])
      if (route) next.push(route)
    }
    root.routes = next
  }

  function saveRoutes() {
    root.pendingRoutesText = JSON.stringify({
      version: 1,
      favourites: root.routes
    }, null, 2) + "\n"
    if (root.routeDirectoryReady) {
      routesFile.setText(root.pendingRoutesText)
      return
    }
    if (!routeDirectoryProcess.running) routeDirectoryProcess.running = true
  }

  function routeMatches(a, b) {
    var keyA = a.desktopId || a.command
    var keyB = b.desktopId || b.command
    return keyA === keyB && a.provider === b.provider
      && (a.protocol || "") === (b.protocol || "")
      && (a.server || "") === (b.server || "")
      && (a.customConfig || "") === (b.customConfig || "")
  }

  function addRoute(route) {
    var normalized = root.normalizeRoute(route)
    if (!normalized) return false
    var next = [normalized]
    for (var i = 0; i < root.routes.length; i++) {
      if (!root.routeMatches(root.routes[i], normalized)) next.push(root.routes[i])
    }
    root.routes = next.slice(0, 20)
    root.saveRoutes()
    return true
  }

  function removeRoute(index) {
    if (index < 0 || index >= root.routes.length) return false
    var next = []
    for (var i = 0; i < root.routes.length; i++) {
      if (i !== index) next.push(root.routes[i])
    }
    root.routes = next
    root.saveRoutes()
    return true
  }

  // Move a favourite from one position to another. Not wired up in the
  // panel right now (drag-to-reorder removed) — kept for a future
  // re-order feature; see the TODO on the favourites MouseArea.
  function moveRoute(from, to) {
    var count = root.routes.length
    if (from === to || from < 0 || from >= count || to < 0 || to >= count) return false
    var next = root.routes.slice()
    var moved = next.splice(from, 1)[0]
    next.splice(to, 0, moved)
    root.routes = next
    root.saveRoutes()
    return true
  }

  // ------------------------------------------------------------- connectivity

  function namespaceHealthFor(id) {
    return root.namespaceHealth[id] || null
  }

  function scheduleEarlyConnectivityCheck(namespaceId) {
    if (namespaceId) root.earlyConnectivityTarget = namespaceId
    earlyConnectivityTimer.restart()
  }

  function runConnectivityChecks() {
    if (!root.connectivityEnabled || root.connectivityChecking) return
    if (!root.daemonAvailable || !root.installed || root.namespaces.length === 0) return
    var queue = []
    for (var i = 0; i < root.namespaces.length; i++) queue.push(root.namespaces[i].name)
    root.connectivityQueue = queue
    root.nextConnectivityCheck()
  }

  function nextConnectivityCheck() {
    if (root.daemonOperationGate() !== "") root.connectivityQueue = []
    if (root.connectivityQueue.length === 0) {
      root.connectivityChecking = false
      root.connectivityTarget = ""
      return
    }
    var id = root.connectivityQueue.shift()

    root.connectivityChecking = true
    root.connectivityTarget = id
    connectivityProcess.command = [root.binary, "check", id, "--json"]
    connectivityProcess.running = true
  }

  function finishConnectivityCheck(exitCode) {
    var id = root.connectivityTarget
    root.connectivityTarget = ""
    var document_ = Parser.parseCheckDocument(checkOutput.text)

    // Prefer the document verdict; a non-zero exit without one counts as a
    // failed probe.
    var connected = document_ ? document_.connected === true : false

    var health = Object.assign({}, root.namespaceHealth)
    var entry = health[id] || { connected: false, latencyMs: null, failures: 0 }
    if (id !== "") {
      var failures = connected ? 0 : (entry.failures || 0) + 1
      health[id] = {
        connected: connected,
        latencyMs: document_ && document_.ipv4LatencyMs !== null
          ? document_.ipv4LatencyMs
          : (document_ ? document_.ipv6LatencyMs : null),
        failures: failures
      }
      // Forget health for namespaces that no longer exist.
      var alive = {}
      for (var i = 0; i < root.namespaces.length; i++) {
        var nsId = root.namespaces[i].name
        alive[nsId] = health[nsId] || { connected: true, latencyMs: null, failures: 0 }
      }
      root.namespaceHealth = alive
    }
    root.nextConnectivityCheck()
  }

  // ------------------------------------------------------------------- stops

  // `vopono stop` is forwarded through the daemon, so no sudo prompt.
  function stopApplication(pid) {
    return root.queueStop(["stop", "application", String(pid)])
  }

  function stopNamespace(id) {
    return root.queueStop(["stop", "namespace", String(id)])
  }

  function queueStop(args) {
    var gate = root.daemonOperationGate()
    if (gate !== "") {
      root.lastError = gate
      root.stopQueue = []
      return false
    }
    if (stopProcess.running) {
      root.stopQueue.push(args)
      return true
    }
    stopProcess.command = [root.binary].concat(args)
    stopProcess.running = true
    return true
  }

  property var stopQueue: []

  // ------------------------------------------------------------------ objects

  Item {
    id: probesHost

    Process {
      id: versionProbe
      command: [root.binary, "--version"]
      stdout: StdioCollector {
        id: versionOutput
        waitForEnd: true
        // `vopono --version` prints "vopono 1.0.1": keep the bare semantic
        // version so comparisons and messages stay clean.
        onStreamFinished: root.installedVersion = Parser.semanticVersion(text)
          || String(text || "").trim()
      }
      stderr: StdioCollector { waitForEnd: true }
      onExited: function(exitCode) {
        root.versionChecked = true
        root.installed = exitCode === 0
        if (root.installed) {
          if (root.lastError === "Vopono is not installed or not on PATH.")
            root.lastError = ""
          Qt.callLater(root.refreshProviders)
          Qt.callLater(root.refreshStatus)
        } else {
          root.lastError = "Vopono is not installed or not on PATH."
          root.namespaces = []
          root.providers = []
          root.daemonAvailable = false
        }
      }
    }

    Process {
      id: wireguardDepProbe
      command: ["which", "wg"]
      onExited: function(exitCode) {
        root.hasWireguardTools = exitCode === 0
        root.depsChecked = true
      }
    }

    Process {
      id: openvpnDepProbe
      command: ["which", "openvpn"]
      onExited: function(exitCode) {
        root.hasOpenVpn = exitCode === 0
        root.depsChecked = true
      }
    }

    Process {
      id: statusProcess
      command: [root.binary, "status", "--json"]
      stdout: StdioCollector {
        id: statusOutput
        waitForEnd: true
      }
      stderr: StdioCollector {
        id: statusErrorOutput
        waitForEnd: true
      }
      onExited: function(exitCode) { root.finishStatus(exitCode) }
    }

    Process {
      id: providersProcess
      command: [root.binary, "providers", "--json"]
      stdout: StdioCollector {
        id: providersOutput
        waitForEnd: true
      }
      stderr: StdioCollector { waitForEnd: true }
      onExited: function(exitCode) { root.finishProviders(exitCode) }
    }

    Process {
      id: daemonSocketProbe
      command: ["test", "-S", root.daemonSocket]
      onExited: function(exitCode) { root.daemonAvailable = exitCode === 0 }
    }

    // Legacy TSV path for vopono builds without status --json.
    Process {
      id: namespaceProcess
      command: [root.binary, "list", "namespaces"]
      stdout: StdioCollector {
        waitForEnd: true
        onStreamFinished: root.legacyNamespaceOutput = String(text || "")
      }
      stderr: StdioCollector {
        id: namespaceErrorOutput
        waitForEnd: true
      }
      onExited: function(exitCode) { root.legacyPartFinished("namespaces", exitCode) }
    }

    Process {
      id: applicationProcess
      command: [root.binary, "list", "applications"]
      stdout: StdioCollector {
        waitForEnd: true
        onStreamFinished: root.legacyApplicationOutput = String(text || "")
      }
      stderr: StdioCollector {
        id: applicationErrorOutput
        waitForEnd: true
      }
      onExited: function(exitCode) { root.legacyPartFinished("applications", exitCode) }
    }

    Process {
      id: serversProcess
      command: []
      property int requestSerial: 0
      stdout: StdioCollector {
        id: serverOutput
        waitForEnd: true
      }
      stderr: StdioCollector {
        id: serverErrorOutput
        waitForEnd: true
      }
      onExited: function(exitCode) { root.finishServers(exitCode) }
    }

    Process {
      id: browserCheckProcess
      command: []
      stdout: StdioCollector {
        id: browserCheckOutput
        waitForEnd: true
      }
      stderr: StdioCollector { waitForEnd: true }
      onExited: function(exitCode) { root.finishBrowserCheck() }
    }

    Process {
      id: syncTerminalProcess
      command: []
      stdout: StdioCollector { waitForEnd: true }
      stderr: StdioCollector { waitForEnd: true }
      onExited: function(exitCode) { root.refreshProviders() }
    }

    Process {
      id: updateTerminalProcess
      command: []
      stdout: StdioCollector { waitForEnd: true }
      stderr: StdioCollector { waitForEnd: true }
      onExited: function(exitCode) { root.finishUpdate() }
    }

    Process {
      id: daemonRestartProcess
      command: []
      stdout: StdioCollector { waitForEnd: true }
      stderr: StdioCollector { waitForEnd: true }
      onExited: function(exitCode) { root.finishDaemonRestart() }
    }

    Process {
      id: stopProcess
      command: []
      stdout: StdioCollector { waitForEnd: true }
      stderr: StdioCollector {
        id: stopErrorOutput
        waitForEnd: true
      }
      onExited: function(exitCode) {
        if (exitCode !== 0) {
          var details = String(stopErrorOutput.text || "").trim()
          root.lastError = "Stop failed" + (details !== "" ? ": " + details : ".")
        }
        Qt.callLater(root.refreshStatus)
        if (root.stopQueue.length > 0) {
          var next = root.stopQueue.shift()
          root.queueStop(next)
        }
      }
    }

    Process {
      id: connectivityProcess
      command: []
      stdout: StdioCollector {
        id: checkOutput
        waitForEnd: true
      }
      stderr: StdioCollector { waitForEnd: true }
      onExited: function(exitCode) { root.finishConnectivityCheck(exitCode) }
    }

    Process {
      id: filePickProcess
      command: []
      stdout: StdioCollector {
        id: filePickOutput
        waitForEnd: true
      }
      stderr: StdioCollector {
        id: filePickErrorOutput
        waitForEnd: true
      }
      onExited: function(exitCode) { root.finishFilePick(exitCode) }
    }

    Process {
      id: readConfigProcess
      command: []
      stdout: StdioCollector {
        id: readConfigOutput
        waitForEnd: true
      }
      stderr: StdioCollector { waitForEnd: true }
      onExited: function(exitCode) { root.finishConfigRead(exitCode) }
    }

    Process {
      id: routeDirectoryProcess
      command: ["mkdir", "-p", root.routeDirectory]
      onExited: function(exitCode) {
        if (exitCode !== 0) {
          root.lastError = "Could not create " + root.routeDirectory
          return
        }
        root.routeDirectoryReady = true
        if (root.pendingRoutesText !== "") routesFile.setText(root.pendingRoutesText)
      }
    }

    FileView {
      id: routesFile
      path: root.routesPath
      watchChanges: true
      atomicWrites: true
      printErrors: false
      onLoaded: root.loadRoutes(text())
      onLoadFailed: root.loadRoutes("")
      onFileChanged: reload()
    }

    // vopono touches ~/.config/vopono/.last-sync after every completed
    // sync; watching it is how the widget notices a finished terminal sync.
    FileView {
      id: syncStampWatch
      path: root.routeDirectory + "/.last-sync"
      watchChanges: true
      printErrors: false
      onFileChanged: root.finishSync()
      onLoaded: if (root.awaitingSync) root.finishSync()
    }
  }

  // Safety net: stop showing "Syncing…" if the user abandons the terminal.
  Timer {
    id: awaitSyncTimeoutTimer
    interval: 13 * 60 * 1000
    repeat: false
    onTriggered: root.awaitingSync = false
  }

  // After the daemon restart terminal closes, give systemd a moment before
  // re-reading the daemon's version through `vopono status --json`.
  Timer {
    id: daemonRestartRecheckTimer
    interval: 4000
    repeat: false
    onTriggered: root.refreshStatus()
  }

  Timer {
    id: earlyConnectivityTimer
    interval: 6000
    repeat: false
    onTriggered: {
      if (root.earlyConnectivityTarget !== "" && root.namespaces.length > 0) {
        // Probe just the freshly launched namespace first; the regular cycle
        // covers the rest shortly after.
        var target = root.earlyConnectivityTarget
        root.earlyConnectivityTarget = ""
        var known = false
        for (var i = 0; i < root.namespaces.length; i++) {
          if (root.namespaces[i].name === target) { known = true; break }
        }
        if (known) {
          root.connectivityQueue = [target]
          root.nextConnectivityCheck()
          return
        }
      }
      root.runConnectivityChecks()
    }
  }

  Timer {
    id: connectivityTimer
    interval: root.connectivityIntervalSec * 1000
    repeat: true
    running: true
    onTriggered: root.runConnectivityChecks()
  }

  Component {
    id: launchJobComponent

    Process {
      id: launchJob
      property string appLabel: ""
      property bool reportSeen: false
      // The stderr collector keeps the failure details for exit reporting;
      // stdout uses a line parser because vopono emits its launch report as
      // the first line and then streams the application's own output.
      stdout: SplitParser {
        onRead: function(line) { root.handleLaunchOutput(launchJob, line) }
      }
      stderr: StdioCollector {
        id: errorOutput
        waitForEnd: true
      }
      property alias errorText: errorOutput.text
      onStarted: root.launchJobStarted(launchJob)
      onExited: function(exitCode) { root.launchJobFinished(launchJob, exitCode) }
    }
  }

  Component.onCompleted: {
    root.startProbeProcesses()
    Qt.callLater(root.refreshProviders)
    Qt.callLater(root.refreshStatus)
    Qt.callLater(function() { routesFile.reload() })
  }
}
