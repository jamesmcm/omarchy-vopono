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
  property bool versionChecked: false
  property bool legacyStatusFallbackUsed: false
  property bool daemonAvailable: false
  property string daemonVersion: ""
  property bool daemonCompatible: true
  property bool launching: false
  property bool syncing: false
  property int syncRefreshAttempts: 0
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

  property bool routeDirectoryReady: false
  property string pendingRoutesText: ""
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

  function providerEntry(value) {
    var wanted = String(value || "")
    for (var i = 0; i < root.providers.length; i++) {
      if (root.providers[i].value === wanted) return root.providers[i]
    }
    return null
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

  readonly property bool ready: root.installed && root.daemonAvailable
  readonly property int activeCount: root.namespaces.length
  // Overall widget health. Named "health" because Item already has a state
  // property.
  readonly property string health: {
    if (!root.installed) return "missing"
    if (root.dependencyProblem !== "") return "dependencies"
    if (root.lastError !== "" || root.statusError !== "") return "error"
    if (!root.daemonAvailable) return "daemon"
    return root.activeCount > 0 ? "active" : "inactive"
  }

  // Background refreshes stay silent; only real states reach the label.
  readonly property string stateText: {
    if (root.health === "missing") return "Vopono not installed"
    if (root.health === "dependencies") return root.dependencyProblem
    if (root.health === "daemon") return "Daemon unavailable"
    if (root.health === "error") return "Needs attention"
    return root.health === "active" ? "Active" : "Ready"
  }

  readonly property string errorText: root.lastError !== "" ? root.lastError
    : (root.statusError !== "" ? root.statusError : root.serverError)

  readonly property bool hasReportedError: root.errorText !== ""

  readonly property string diagnoseScriptPath: {
    var url = Qt.resolvedUrl("bin/diagnose-vopono").toString()
    return url.indexOf("file://") === 0 ? url.slice("file://".length) : url
  }

  function setting(name, fallback) {
    var value = root.settings ? root.settings[name] : undefined
    return value === undefined || value === null ? fallback : value
  }

  function dismissErrors() {
    root.lastError = ""
    root.statusError = ""
    root.serverError = ""
    root.refresh()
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
    root.daemonCompatible = document_.daemonCompatible !== false
    root.statusError = ""
  }

  function finishStatus(exitCode) {
    var document_ = Parser.parseStatusDocument(statusOutput.text)
    var usable = exitCode === 0 && statusOutput.text.trim().charAt(0) === "{"
    if (usable) {
      root.applyStatus(document_)
      return
    }
    // Older vopono without status --json: fall back to the TSV lists once.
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

  function dependencyGate(provider, protocol) {
    if (!root.installed) return "Vopono is not installed or not on PATH."
    if (!root.daemonAvailable) {
      return "Vopono daemon isn't running. Enable it with: sudo systemctl enable --now vopono"
    }
    if (root.usesWireguard(provider, protocol) && !root.hasWireguardTools) {
      return "wireguard-tools is required for WireGuard tunnels. Install it with: sudo pacman -S wireguard-tools"
    }
    if (root.usesOpenVpn(provider, protocol) && !root.hasOpenVpn) {
      return "openvpn is required for OpenVPN tunnels. Install it with: sudo pacman -S openvpn"
    }
    return ""
  }

  // ------------------------------------------------------------ browser guard

  function voponoManagedPids() {
    var pids = {}
    for (var i = 0; i < root.namespaces.length; i++) {
      var applications = root.namespaces[i].applications || []
      for (var j = 0; j < applications.length; j++) {
        var pid = Number(applications[j].pid)
        if (pid > 0) pids[pid] = true
      }
    }
    return pids
  }

  // Blocks browsers that are already running on the host: vopono would only
  // warn while the app silently rejoined the existing (non-VPN) process.
  function checkBrowserBeforeLaunch(comm, callback) {
    var candidates = [comm]
    if (comm.length > 15) candidates.push(comm.slice(0, 15))
    root.browserCheckQueue = candidates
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
    browserCheckProcess.command = ["pgrep", "-x", comm]
    browserCheckProcess.running = true
  }

  property var browserCheckQueue: []
  property var browserCheckCallback: null

  function finishBrowserCheck() {
    var pids = []
    var text = String(browserCheckOutput.text || "").trim()
    if (text !== "") pids = text.split("\n")
    if (pids.length > 0) {
      var managed = root.voponoManagedPids()
      var outside = []
      for (var i = 0; i < pids.length; i++) {
        var pid = Number(pids[i])
        if (pid > 0 && !managed[pid]) outside.push(pid)
      }
      var callback = root.browserCheckCallback
      root.browserCheckCallback = null
      if (callback) {
        callback({
          comm: String(browserCheckProcess.command[2] || ""),
          outsidePids: outside,
          totalPids: pids.length
        })
      }
      return
    }
    root.nextBrowserCheck()
  }

  // ------------------------------------------------------------------- launch

  function launch(applicationCommand, appLabel, provider, protocol, server, customConfig) {
    var commandText = String(applicationCommand || "").trim()
    var providerText = String(provider || "").trim()
    var serverText = String(server || "").trim()
    var configPath = String(customConfig || root.customConfigPath || "").trim()
    // Custom configs may not have a detected protocol; fall back to the
    // detection result so dependency checks still apply.
    var protocolText = String(protocol || "").trim()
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

    var comm = Parser.browserComm(commandText)
    if (comm !== "") {
      root.checkBrowserBeforeLaunch(comm, function(detection) {
        if (detection) {
          if (detection.outsidePids.length > 0) {
            root.lastError = "Cannot launch " + comm + ": it is already running outside the VPN"
              + " (PID " + detection.outsidePids.join(", ") + "). The window would rejoin that process"
              + " instead of using the tunnel. Close it first or choose a different browser."
          } else {
            root.lastError = "Cannot launch " + comm + ": it is already running through another"
              + " vopono namespace. The new window would rejoin that process."
          }
          return
        }
        root.startLaunchJob(commandText, appLabel, providerText, protocolText, serverText, configPath)
      })
      return true
    }

    return root.startLaunchJob(commandText, appLabel, providerText, protocolText, serverText, configPath)
  }

  function startLaunchJob(commandText, appLabel, providerText, protocolText, serverText, configPath) {
    var command = [root.binary, "exec"]
    if (providerText === "Custom") {
      command.push("--custom", configPath)
      if (protocolText) command.push("--protocol", root.protocolCliValue(protocolText))
    } else {
      command.push("--provider", providerText)
      if (protocolText) command.push("--protocol", root.protocolCliValue(protocolText))
      if (serverText) command.push("--server", serverText)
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
    job.running = true
    return true
  }

  function launchRoute(route) {
    if (!route) return false
    return root.launch(route.command, route.name, route.provider, route.protocol,
      route.server, route.customConfig)
  }

  function launchJobStarted(job) {
    root.launching = false
    root.lastError = ""
    Qt.callLater(root.refreshStatus)
  }

  function launchJobFinished(job, exitCode) {
    if (exitCode !== 0) {
      var details = String(job.errorText || job.outputText || "").trim()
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

  // --------------------------------------------------------------------- sync

  function sync(provider, protocol) {
    if (syncTerminalProcess.running) return false
    var providerText = String(provider || "").trim()
    var protocolText = String(protocol || "").trim()
    if (!providerText) {
      root.lastError = "Choose a provider before syncing."
      return false
    }
    if (providerText === "Custom") {
      root.lastError = "Custom configs are picked directly — nothing to sync."
      return false
    }
    if (providerText === "Warp" || protocolText === "Warp") {
      root.lastError = "Cloudflare Warp does not use vopono provider sync."
      return false
    }
    if (!protocolText) {
      root.lastError = "Choose a protocol before syncing."
      return false
    }

    syncTerminalProcess.command = [
      root.omarchyLaunchFloatingTerminal(),
      "vopono sync " + providerText + " --protocol " + root.protocolCliValue(protocolText)
    ]
    root.syncing = true
    root.lastError = ""
    root.syncRefreshAttempts = 0
    syncTerminalProcess.running = true
    return true
  }

  function omarchyLaunchFloatingTerminal() {
    return "omarchy-launch-floating-terminal-with-presentation"
  }

  function finishSyncTerminal(exitCode) {
    root.syncing = false
    // The sync itself keeps running in the floating terminal; poll the
    // provider report a few times so freshly synced configs appear.
    root.syncRefreshAttempts = 6
    syncRefreshTimer.restart()
    root.refreshProviders()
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
    if (exitCode !== 0 && picked === "") {
      root.lastError = "Could not open the file picker."
      return
    }
    if (picked === "") return // user cancelled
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
    var provider = String(route.provider || "").trim()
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

  // ------------------------------------------------------------------ diagnose

  function diagnose() {
    if (diagnoseTerminalProcess.running) return
    diagnoseTerminalProcess.command = [
      root.omarchyLaunchFloatingTerminal(),
      root.diagnoseScriptPath
    ]
    diagnoseTerminalProcess.running = true
  }

  // ------------------------------------------------------------------ objects

  Item {
    id: probesHost

    Process {
      id: versionProbe
      command: [root.binary, "--version"]
      stdout: StdioCollector { waitForEnd: true }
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
      onExited: function(exitCode) { root.finishSyncTerminal(exitCode) }
    }

    Process {
      id: diagnoseTerminalProcess
      command: []
      stdout: StdioCollector { waitForEnd: true }
      stderr: StdioCollector { waitForEnd: true }
    }

    Process {
      id: filePickProcess
      command: []
      stdout: StdioCollector {
        id: filePickOutput
        waitForEnd: true
      }
      stderr: StdioCollector { waitForEnd: true }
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
  }

  Timer {
    id: syncRefreshTimer
    interval: 5000
    repeat: true
    triggeredOnStart: false
    onTriggered: {
      root.refreshProviders()
      if (root.syncRefreshAttempts <= 0) stop()
      root.syncRefreshAttempts--
    }
  }

  Component {
    id: launchJobComponent

    Process {
      id: launchJob
      property string appLabel: ""
      property string routeName: ""
      stdout: StdioCollector {
        id: output
        waitForEnd: true
      }
      stderr: StdioCollector {
        id: errorOutput
        waitForEnd: true
      }
      property alias outputText: output.text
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
