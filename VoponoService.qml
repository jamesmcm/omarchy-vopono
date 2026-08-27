import QtQuick
import Quickshell
import Quickshell.Io
import "VoponoParser.js" as Parser

// The only object in the plugin that talks to vopono. The UI never constructs
// shell command strings; every Process receives an argv-style command array.
Item {
  id: root
  visible: false

  property var settings: ({})
  readonly property string home: Quickshell.env("HOME")
  readonly property string binary: String(root.setting("voponoBinary", "vopono"))
  readonly property string daemonSocket: "/run/vopono.sock"
  readonly property string routeDirectory: root.home + "/.config/vopono"
  readonly property string routesPath: root.routeDirectory + "/omarchy.json"

  property bool installed: false
  property bool wgAvailable: false
  property bool openvpnAvailable: false
  property bool wgChecked: false
  property bool openvpnChecked: false
  property string version: ""
  property string daemonVersion: ""
  property bool daemonCompatible: true
  property bool daemonVersionKnown: false
  property bool daemonAvailable: false
  property bool refreshing: false
  property bool launching: false
  property bool syncing: false
  property string lastError: ""
  property string statusError: ""
  property string serverError: ""
  property var namespaces: []
  property var routes: []
  property var servers: []
  property string serverProvider: ""
  property string serverProtocol: ""
  property bool serversLoading: false
  property int serverRequestSerial: 0
  property bool routeDirectoryReady: false
  property bool versionChecked: false
  property string pendingRoutesText: ""
  property string namespaceOutput: ""
  property string namespaceError: ""
  property string applicationOutput: ""
  property string applicationError: ""
  property int pendingStatusParts: 0
  property var launchJobs: []

  readonly property var providers: [
    { value: "PrivateInternetAccess", label: "Private Internet Access", description: "WireGuard / OpenVPN" },
    { value: "Mullvad", label: "Mullvad", description: "WireGuard" },
    { value: "ProtonVPN", label: "ProtonVPN", description: "WireGuard / OpenVPN" },
    { value: "MozillaVPN", label: "Mozilla VPN", description: "WireGuard" },
    { value: "AzireVPN", label: "AzireVPN", description: "WireGuard" },
    { value: "AirVPN", label: "AirVPN", description: "OpenVPN" },
    { value: "IVPN", label: "IVPN", description: "WireGuard / OpenVPN" },
    { value: "NordVPN", label: "NordVPN", description: "OpenVPN" },
    { value: "Warp", label: "Cloudflare Warp", description: "Warp" }
  ]

  readonly property bool ready: root.installed && root.daemonAvailable
  readonly property int activeCount: root.namespaces.length
  readonly property bool versionMismatch: root.installed && root.daemonAvailable
    && root.daemonVersionKnown
    && root.version !== "" && root.daemonVersion !== ""
    && root.version !== root.daemonVersion
  readonly property bool toolsMissing: root.installed
    && (!root.wgAvailable || !root.openvpnAvailable)
  readonly property string versionMismatchText: {
    var base = "Vopono CLI " + root.version + " but the daemon is " + root.daemonVersion + "."
    return root.daemonCompatible
      ? base + " Restart the daemon to match: sudo systemctl restart vopono"
      : base + " Major versions differ; update vopono and restart the daemon."
  }
  readonly property string missingToolsText: {
    var missing = []
    if (!root.wgAvailable) missing.push("wireguard-tools (wg)")
    if (!root.openvpnAvailable) missing.push("openvpn")
    return missing.join(", ")
  }
  readonly property string state: {
    if (!root.installed) return "missing"
    if (root.syncing || root.launching || root.refreshing) return "busy"
    if (root.lastError !== "" || root.statusError !== "" || root.versionMismatch) return "error"
    if (!root.daemonAvailable) return "daemon"
    return root.activeCount > 0 ? "active" : "inactive"
  }
  readonly property string stateText: {
    if (root.state === "missing") return "Vopono not installed"
    if (root.state === "daemon") return "Daemon unavailable"
    if (root.state === "busy") return root.syncing ? "Syncing…" : "Refreshing…"
    if (root.state === "error") return "Needs attention"
    return root.state === "active" ? "Active" : "Ready"
  }
  readonly property string errorText: root.lastError !== "" ? root.lastError
    : (root.statusError !== "" ? root.statusError : root.serverError)

  function setting(name, fallback) {
    var value = root.settings ? root.settings[name] : undefined
    return value === undefined || value === null ? fallback : value
  }

  function protocolOptions(provider) {
    var value = String(provider || "")
    if (value === "Warp") {
      return [{ value: "Warp", label: "Warp", description: "Cloudflare Warp" }]
    }
    if (value === "Mullvad" || value === "MozillaVPN" || value === "AzireVPN") {
      return [{ value: "Wireguard", label: "WireGuard", description: "WireGuard tunnel" }]
    }
    if (value === "AirVPN" || value === "NordVPN") {
      return [{ value: "OpenVpn", label: "OpenVPN", description: "OpenVPN tunnel" }]
    }
    return [
      { value: "Wireguard", label: "WireGuard", description: "WireGuard tunnel" },
      { value: "OpenVpn", label: "OpenVPN", description: "OpenVPN tunnel" }
    ]
  }

  function requiresServer(provider, protocol) {
    return String(provider || "") !== "Warp" && String(protocol || "") !== "Warp"
  }

  function startProbeProcesses() {
    if (!root.versionChecked && !versionProbe.running) versionProbe.running = true
    if (!root.wgChecked && !wgProbe.running) wgProbe.running = true
    if (!root.openvpnChecked && !openvpnProbe.running) openvpnProbe.running = true
    if (!daemonProbe.running) daemonProbe.running = true
  }

  function refresh() {
    root.startProbeProcesses()
    root.refreshStatus()
  }

  function refreshStatus() {
    root.startProbeProcesses()
    if (!root.versionChecked) return
    if (!root.installed) {
      root.refreshing = false
      root.namespaces = []
      return
    }
    if (namespaceProcess.running || applicationProcess.running) return
    root.refreshing = true
    root.statusError = ""
    root.namespaceOutput = ""
    root.namespaceError = ""
    root.applicationOutput = ""
    root.applicationError = ""
    root.pendingStatusParts = 2
    namespaceProcess.running = true
    applicationProcess.running = true
  }

  function statusPartFinished(kind, exitCode) {
    if (kind === "namespaces" && exitCode !== 0) {
      root.namespaceError = String(namespaceErrorOutput.text || "").trim()
    }
    if (kind === "applications" && exitCode !== 0) {
      root.applicationError = String(applicationErrorOutput.text || "").trim()
    }
    root.pendingStatusParts = Math.max(0, root.pendingStatusParts - 1)
    if (root.pendingStatusParts !== 0) return

    var errors = []
    if (root.namespaceError !== "") errors.push(root.namespaceError)
    if (root.applicationError !== "") errors.push(root.applicationError)
    if (errors.length > 0) {
      root.statusError = errors.join(" ")
      root.refreshing = false
      return
    }

    root.namespaces = Parser.mergeStatus(root.namespaceOutput, root.applicationOutput)
    root.statusError = ""
    root.refreshing = false
  }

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
    if (serversProcess.running) return

    root.serversLoading = true
    serversProcess.requestSerial = requestSerial
    serversProcess.command = [
      root.binary,
      "servers",
      requestedProvider,
      "--protocol",
      requestedProtocol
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
      root.serverError = String(serverErrorOutput.text || "").trim()
      if (root.serverError === "") root.serverError = "No synced server configs were found."
      return
    }
    root.servers = Parser.parseServers(serverOutput.text)
    if (root.servers.length === 0) root.serverError = "No synced server configs were found."
  }

  function launch(applicationCommand, appLabel, provider, protocol, server) {
    var commandText = String(applicationCommand || "").trim()
    var providerText = String(provider || "").trim()
    var protocolText = String(protocol || "").trim()
    var serverText = String(server || "").trim()

    if (!commandText) {
      root.lastError = "Choose an application or enter a custom command."
      return false
    }
    if (!root.installed) {
      root.lastError = "Vopono is not installed or not on PATH."
      return false
    }
    if (!root.daemonAvailable) {
      root.lastError = "Vopono daemon isn't running. Enable it with: sudo systemctl enable --now vopono"
      return false
    }
    if (!providerText || !protocolText) {
      root.lastError = "Choose a provider and protocol."
      return false
    }
    if (root.requiresServer(providerText, protocolText) && !serverText) {
      root.lastError = "Enter a server prefix or choose a synced server."
      return false
    }

    var command = [
      root.binary,
      "exec",
      "--provider",
      providerText,
      "--protocol",
      protocolText
    ]
    if (serverText) command.push("--server", serverText)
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
    return root.launch(route.command, route.name, route.provider, route.protocol, route.server)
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

  function sync(provider, protocol) {
    if (syncProcess.running) return false
    var providerText = String(provider || "").trim()
    var protocolText = String(protocol || "").trim()
    if (!providerText || !protocolText) {
      root.lastError = "Choose a provider and protocol before syncing."
      return false
    }
    if (providerText === "Warp" || protocolText === "Warp") {
      root.lastError = "Cloudflare Warp does not use vopono provider sync."
      return false
    }

    syncProcess.command = [
      root.binary,
      "sync",
      providerText,
      "--protocol",
      protocolText
    ]
    root.syncing = true
    root.lastError = ""
    syncProcess.running = true
    return true
  }

  function finishSync(exitCode) {
    root.syncing = false
    if (exitCode !== 0) {
      var details = String(syncErrorOutput.text || syncOutput.text || "").trim()
      root.lastError = details !== "" ? details : "Provider sync failed."
      return
    }
    root.serverError = ""
    root.refreshServers(root.serverProvider, root.serverProtocol)
  }

  function finishDaemonStatus(exitCode) {
    if (exitCode !== 0) {
      root.daemonVersionKnown = false
      root.daemonVersion = ""
      root.daemonCompatible = true
      return
    }
    var raw = String(daemonStatusOutput.text || "").trim()
    var parsed = null
    try {
      parsed = JSON.parse(raw)
    } catch (error) {
      parsed = null
    }
    if (!parsed) {
      root.daemonVersionKnown = false
      root.daemonVersion = ""
      root.daemonCompatible = true
      return
    }
    root.daemonVersion = String(parsed.version || "")
    root.daemonCompatible = parsed.compatible !== false
    root.daemonVersionKnown = true
  }

  function normalizeRoute(route) {
    if (!route || typeof route !== "object") return null
    var command = String(route.command || "").trim()
    var provider = String(route.provider || "").trim()
    var protocol = String(route.protocol || "").trim()
    var server = String(route.server || "").trim()
    if (!command || !provider || !protocol) return null
    return {
      name: String(route.name || Parser.commandLabel(command) || "Vopono route"),
      desktopId: String(route.desktopId || ""),
      command: command,
      provider: provider,
      protocol: protocol,
      server: server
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
      : (parsed && Array.isArray(parsed.routes) ? parsed.routes : [])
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
      routes: root.routes
    }, null, 2) + "\n"
    if (root.routeDirectoryReady) {
      routesFile.setText(root.pendingRoutesText)
      return
    }
    if (!routeDirectoryProcess.running) routeDirectoryProcess.running = true
  }

  function addRoute(route) {
    var normalized = root.normalizeRoute(route)
    if (!normalized) return false
    var next = []
    var key = normalized.desktopId || normalized.command
    for (var i = 0; i < root.routes.length; i++) {
      var existing = root.routes[i]
      var existingKey = existing.desktopId || existing.command
      if (existingKey === key && existing.provider === normalized.provider
          && existing.protocol === normalized.protocol && existing.server === normalized.server) {
        continue
      }
      next.push(existing)
    }
    next.unshift(normalized)
    root.routes = next.slice(0, 20)
    root.saveRoutes()
    return true
  }

  Item {
    id: probesHost

    Process {
      id: versionProbe
      command: [root.binary, "--version"]
      stdout: StdioCollector {
        id: versionOutput
        waitForEnd: true
      }
      stderr: StdioCollector { waitForEnd: true }
      onExited: function(exitCode) {
        root.versionChecked = true
        root.installed = exitCode === 0
        if (root.installed) {
          var text = String(versionOutput.text || "").trim()
          var match = text.match(/(\d+\.\d+\.\d+(?:[-+][0-9A-Za-z.-]+)?)/)
          root.version = match ? match[1] : text
          if (root.lastError === "Vopono is not installed or not on PATH.")
            root.lastError = ""
          Qt.callLater(root.refreshStatus)
        } else {
          root.version = ""
          root.lastError = "Vopono is not installed or not on PATH."
          root.refreshing = false
          root.namespaces = []
        }
      }
    }

    Process {
      id: wgProbe
      command: ["command", "-v", "wg"]
      onExited: function(exitCode) {
        root.wgAvailable = exitCode === 0
        root.wgChecked = true
      }
    }

    Process {
      id: openvpnProbe
      command: ["command", "-v", "openvpn"]
      onExited: function(exitCode) {
        root.openvpnAvailable = exitCode === 0
        root.openvpnChecked = true
      }
    }

    Process {
      id: daemonProbe
      command: ["test", "-S", root.daemonSocket]
      onExited: function(exitCode) {
        root.daemonAvailable = exitCode === 0
        if (exitCode === 0 && !daemonStatusProcess.running) {
          daemonStatusProcess.command = [root.binary, "daemon", "status", "--json"]
          daemonStatusProcess.running = true
        } else if (exitCode !== 0) {
          root.daemonVersion = ""
          root.daemonVersionKnown = false
        }
      }
    }

    Process {
      id: daemonStatusProcess
      command: []
      stdout: StdioCollector {
        id: daemonStatusOutput
        waitForEnd: true
      }
      stderr: StdioCollector {
        id: daemonStatusErrorOutput
        waitForEnd: true
      }
      onExited: function(exitCode) { root.finishDaemonStatus(exitCode) }
    }

    Process {
      id: namespaceProcess
      command: [root.binary, "list", "namespaces"]
      stdout: StdioCollector {
        id: namespaceOutputCollector
        waitForEnd: true
        onStreamFinished: root.namespaceOutput = String(text || "")
      }
      stderr: StdioCollector {
        id: namespaceErrorOutput
        waitForEnd: true
      }
      onExited: function(exitCode) { root.statusPartFinished("namespaces", exitCode) }
    }

    Process {
      id: applicationProcess
      command: [root.binary, "list", "applications"]
      stdout: StdioCollector {
        id: applicationOutputCollector
        waitForEnd: true
        onStreamFinished: root.applicationOutput = String(text || "")
      }
      stderr: StdioCollector {
        id: applicationErrorOutput
        waitForEnd: true
      }
      onExited: function(exitCode) { root.statusPartFinished("applications", exitCode) }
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
      id: syncProcess
      command: []
      stdout: StdioCollector {
        id: syncOutput
        waitForEnd: true
      }
      stderr: StdioCollector {
        id: syncErrorOutput
        waitForEnd: true
      }
      onExited: function(exitCode) { root.finishSync(exitCode) }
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
    Qt.callLater(root.refreshStatus)
    Qt.callLater(function() { routesFile.reload() })
  }
}
