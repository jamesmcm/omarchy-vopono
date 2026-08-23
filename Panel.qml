import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Ui
import "DesktopEntries.js" as DesktopEntries
import "VoponoParser.js" as Parser

Panel {
  id: root

  moduleName: "io.github.jamesmcm.vopono"
  ipcTarget: "io.github.jamesmcm.vopono"
  manageIpc: false

  // The bar host injects bar, moduleName, and settings. The shell is available
  // through bar.shell and gives us the same app library as the Omarchy menu.
  property var shell: null
  property var manifest: null

  readonly property color foreground: bar ? bar.barForeground : Color.foreground
  readonly property color urgent: bar ? bar.urgent : Color.urgent
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family
  readonly property var appLibrary: bar && bar.shell ? bar.shell.appLibrary : null

  property var applications: []
  property bool applicationInitialized: false
  property string selectedAppId: "__custom__"
  property string selectedAppName: "Custom command"
  property string selectedCommand: ""
  property string selectedProvider: ""
  property string selectedProtocol: ""
  property string selectedServer: ""
  property bool selectedForwarding: false
  property int selectedForwardPort: 0
  property bool favouriteSaved: false

  property bool cursorActive: false
  property string cursorSection: "header"
  property int cursorIndex: 0

  // Panel resize (corner drag handles). Zero means "auto-size to content";
  // manual sizes persist for the shell session and are clamped to the
  // screen by the KeyboardPanel helpers. The card stays anchored to the bar
  // on whichever side it lives, so dragging any corner grows away from the
  // fixed edge automatically.
  property real manualPanelWidth: 0
  property real manualPanelHeight: 0
  readonly property int minPanelWidth: Style.space(320)
  readonly property int minPanelHeight: Style.space(240)

  function effectivePanelWidth() {
    var desired = root.manualPanelWidth > 0 ? root.manualPanelWidth : Style.space(390)
    return panel.fittedContentWidth(desired)
  }

  function effectivePanelHeight(naturalHeight) {
    if (root.manualPanelHeight > 0) {
      var floor = panel.verticalContentInset + Style.space(160)
      return Math.max(floor, panel.cappedContentHeight(root.manualPanelHeight))
    }
    return panel.fittedContentHeight(naturalHeight, Style.space(680))
  }

  readonly property var applicationOptions: {
    var result = [{
      value: "__custom__",
      label: "Custom command…",
      description: "Enter a command manually"
    }]
    for (var i = 0; i < root.applications.length; i++) result.push(root.applications[i])
    return result
  }
  readonly property var protocolOptions: service.protocolOptions(root.selectedProvider)
  readonly property bool providerIsCustom: root.selectedProvider === "Custom"
  // Forwarding availability is a provider + protocol combination; the
  // capability map from `providers --json` decides whether the toggle shows.
  readonly property bool providerHasForwarding: service.providerForwardingFor(
    root.selectedProvider, root.providerIsCustom ? "" : root.selectedProtocol)
  readonly property var selectedProviderEntry: service.providerEntry(root.selectedProvider)
  readonly property bool providerForwardingAutomatic: Boolean(root.selectedProviderEntry
    && root.selectedProviderEntry.portForwardingAutomatic)
  readonly property bool forwardPortMissing: root.selectedForwarding
    && !root.providerForwardingAutomatic && root.selectedForwardPort <= 0
  readonly property bool serverRequired: service.requiresServer(root.selectedProvider, root.selectedProtocol)
  readonly property bool formValid: service.ready
    && root.selectedCommand.trim() !== ""
    && root.selectedProvider !== ""
    && (root.providerIsCustom
      ? service.customConfigPath !== ""
      : root.selectedProtocol !== ""
        && (!root.serverRequired || root.selectedServer.trim() !== ""))
    && !root.forwardPortMissing
  readonly property string indicatorText: {
    var icon = "󰦝"
    if (!Parser.booleanValue(root.setting("showActiveCount", true), true)) return icon
    return root.service.activeCount > 0
      ? icon + " " + root.service.activeCount
      : icon
  }
  readonly property string tooltipText: {
    var lines = ["Vopono"]
    if (!root.service.installed) {
      lines.push("Vopono is not installed")
      return lines.join("\n")
    }
    if (!root.service.daemonAvailable) lines.push("Daemon unavailable")
    var count = root.service.activeCount
    lines.push(count + " active namespace" + (count === 1 ? "" : "s"))
    var shown = 0
    for (var i = 0; i < root.service.namespaces.length && shown < 4; i++) {
      var namespace = root.service.namespaces[i]
      var flag = Parser.countryFlag(namespace.countryCode)
      for (var j = 0; j < namespace.applications.length && shown < 4; j++) {
        var application = namespace.applications[j]
        lines.push((flag ? flag + " " : "")
          + Parser.commandLabel(application.command)
          + " · " + namespace.provider + " · " + namespace.protocol)
        shown++
      }
    }
    return lines.join("\n")
  }

  VoponoService {
    id: voponoService
    settings: root.settings
  }

  readonly property alias service: voponoService
  readonly property alias voponoService: voponoService

  IpcHandler {
    target: root.ipcTarget
    function open(): void { root.open() }
    function close(): void { root.close() }
    function show(): void { root.open() }
    function hide(): void { root.close() }
    function toggle(): void { root.toggle() }
    function refresh(): string { root.service.refresh(); return "ok" }
    function status(): string { return root.service.stateText }
  }

  function refreshApplications() {
    var library = root.appLibrary
    var next = []
    if (library && typeof library.sortedEntries === "function") {
      var rows = library.sortedEntries("")
      for (var i = 0; i < rows.length; i++) {
        var entry = rows[i] && rows[i].entry ? rows[i].entry : rows[i]
        var normalized = DesktopEntries.normalizedEntry(entry)
        if (normalized) next.push(normalized)
      }
    }
    root.applications = next
    if (!root.applicationInitialized && next.length > 0) {
      root.selectApplication(next[0].value)
      root.applicationInitialized = true
    }
  }

  function applicationFor(value) {
    for (var i = 0; i < root.applications.length; i++) {
      if (root.applications[i].value === value) return root.applications[i]
    }
    return null
  }

  function selectApplication(value) {
    var application = root.applicationFor(String(value || ""))
    if (!application) {
      root.selectedAppId = "__custom__"
      root.selectedAppName = "Custom command"
      root.selectedCommand = ""
      if (customCommandField) customCommandField.text = ""
      return
    }
    root.selectedAppId = application.value
    root.selectedAppName = application.label
    root.selectedCommand = application.command
    root.favouriteSaved = false
  }

  function resetServerInput() {
    root.selectedServer = ""
    if (serverPicker) serverPicker.value = ""
  }

  function serverOptionFor(value) {
    var wanted = String(value || "")
    for (var i = 0; i < service.servers.length; i++) {
      if (service.servers[i].value === wanted) return service.servers[i]
    }
    return null
  }

  // The configured default provider only applies while it actually has synced
  // configs; otherwise the first synced provider (or Custom) is used.
  function initializeForm() {
    var options = service.providerOptions
    if (root.selectedProvider === "" || !options.some(function(option) {
          return option.value.toLowerCase() === root.selectedProvider.toLowerCase()
        })) {
      var configuredProvider = String(root.setting("defaultProvider", "")).toLowerCase()
      var match = null
      for (var i = 0; i < options.length; i++) {
        if (configuredProvider !== "" && options[i].value.toLowerCase() === configuredProvider) {
          match = options[i]
          break
        }
      }
      if (match) root.selectedProvider = match.value
      else if (options.length > 0) root.selectedProvider = options[0].value
      else root.selectedProvider = "Custom"
    }
    root.selectProtocolDefaults()
    if (!root.providerIsCustom) {
      root.service.refreshServers(root.selectedProvider, root.selectedProtocol)
    }
  }

  function selectProtocolDefaults() {
    if (root.providerIsCustom) {
      root.selectedProtocol = ""
      return
    }
    var valid = root.protocolOptions
    if (!valid.some(function(option) { return option.value === root.selectedProtocol })) {
      var configuredProtocol = String(root.setting("defaultProtocol", ""))
      var chosen = valid.some(function(option) { return option.value === configuredProtocol })
        ? configuredProtocol
        : (valid.length > 0 ? valid[0].value : "")
      root.selectedProtocol = chosen
    }
  }

  function selectProvider(value) {
    root.selectedProvider = String(value || "")
    root.selectProtocolDefaults()
    root.resetServerInput()
    root.selectedForwarding = false
    root.selectedForwardPort = 0
    root.favouriteSaved = false
    if (!root.providerIsCustom) {
      root.service.refreshServers(root.selectedProvider, root.selectedProtocol)
    }
  }

  function selectProtocol(value) {
    root.selectedProtocol = String(value || "")
    root.resetServerInput()
    root.favouriteSaved = false
    root.service.refreshServers(root.selectedProvider, root.selectedProtocol)
  }

  function launchCurrent() {
    if (!root.formValid) {
      if (!service.installed) service.lastError = "Vopono is not installed or not on PATH."
      else if (!service.daemonAvailable) service.lastError = "Start the vopono daemon before launching applications."
      else if (root.selectedCommand.trim() === "") service.lastError = "Choose an application or enter a custom command."
      else if (root.providerIsCustom && service.customConfigPath === "") service.lastError = "Choose a custom config file first."
      else if (root.selectedProtocol === "") service.lastError = "Choose a protocol."
      else if (root.serverRequired && root.selectedServer.trim() === "")
        service.lastError = "Choose a synced server."
      else if (root.forwardPortMissing) service.lastError = "Enter the port to forward."
      return
    }
    root.service.launch({
      command: root.selectedCommand,
      label: root.selectedAppName,
      provider: root.selectedProvider,
      protocol: root.providerIsCustom ? service.customConfigProtocol : root.selectedProtocol,
      server: root.selectedServer,
      customConfig: root.providerIsCustom ? service.customConfigPath : "",
      forwardingEnabled: root.selectedForwarding,
      forwardPort: root.selectedForwardPort
    })
  }

  function saveCurrentFavourite() {
    if (!root.formValid) {
      if (root.forwardPortMissing) service.lastError = "Enter the port to forward."
      return
    }
    var label = root.selectedAppName
    var countryCode = ""
    var country = ""
    if (root.providerIsCustom) {
      label += " · " + Parser.commandLabel(service.customConfigPath)
    } else {
      if (root.selectedServer.trim() !== "") label += " · " + root.selectedServer.trim()
      var option = root.serverOptionFor(root.selectedServer)
      if (option) {
        countryCode = option.countryCode
        country = option.country
      }
    }
    if (root.selectedForwarding) {
      label += root.providerForwardingAutomatic
        ? " · port fwd"
        : " · port " + root.selectedForwardPort
    }
    root.favouriteSaved = root.service.addRoute({
      name: label,
      desktopId: root.selectedAppId === "__custom__" ? "" : root.selectedAppId,
      command: root.selectedCommand,
      provider: root.selectedProvider,
      protocol: root.providerIsCustom ? service.customConfigProtocol : root.selectedProtocol,
      server: root.selectedServer,
      customConfig: root.providerIsCustom ? service.customConfigPath : "",
      forwardingEnabled: root.selectedForwarding,
      forwardPort: root.selectedForwardPort,
      countryCode: countryCode,
      country: country
    })
  }

  function launchRoute(route) {
    if (!route) return
    root.service.launchRoute(route)
  }

  // Clicking a favourite (or pressing Enter on it) loads its settings into
  // the form below — Launch is the explicit action. This makes it quick to
  // reuse a favourite's setup for a different server or application.
  function loadFavouriteIntoForm(route) {
    if (!route) return
    // Canonical value (lowercase report id) so providerEntry matches and
    // the protocol/forwarding controls stay populated.
    var provider = service.canonicalProviderValue(route.provider)

    // Application: prefer the registered desktop entry so label/description
    // stay accurate; fall back to the stored command.
    var application = route.desktopId ? root.applicationFor(route.desktopId) : null
    if (application) {
      root.selectedAppId = application.value
      root.selectedAppName = application.label
      root.selectedCommand = application.command
    } else {
      root.selectedAppId = "__custom__"
      root.selectedAppName = Parser.commandLabel(route.command)
      root.selectedCommand = route.command
    }

    root.selectedProvider = provider
    var validProtocols = root.protocolOptions
    // Keep the favourite's protocol even when the picker hasn't loaded yet;
    // vopono validates the combination at launch.
    root.selectedProtocol = String(route.protocol
      || (validProtocols.length > 0 ? validProtocols[0].value : ""))

    root.resetServerInput()
    root.selectedServer = String(route.server || "")
    if (serverPicker) serverPicker.value = root.selectedServer

    // Custom favourites carry their own config file; restore it so the form
    // reflects the favourite rather than the previously picked file.
    if (provider === "Custom") {
      service.customConfigPath = String(route.customConfig || "")
      service.customConfigProtocol = String(route.protocol || "")
    }

    root.selectedForwarding = route.forwardingEnabled === true
    root.selectedForwardPort = Math.round(Number(route.forwardPort || 0)) || 0

    root.favouriteSaved = false
    if (!root.providerIsCustom) {
      root.service.refreshServers(root.selectedProvider, root.selectedProtocol)
    }
  }

  function copyErrorText() {
    var message = service.errorText
    if (message === "") return
    root.copyValue(message)
  }

  function copyValue(value) {
    if (value === undefined || value === null || value === "") return
    Quickshell.execDetached(["bash", "-c", "printf %s " + Util.shellQuote(String(value)) + " | wl-copy"])
  }

  // Copy-on-click segments inside rich-text labels (ports, netns names, PIDs).
  // Underlined so they read as interactive, but in the surrounding text colour.
  function link(value) {
    return '<a href="copy:' + value + '"><u>' + value + '</u></a>'
  }

  // Sync runs plain `vopono sync`: its interactive TUI is where providers are
  // chosen, so new providers can be set up right from the widget. The service
  // watches for freshly synced configs and refreshes when they appear.
  function syncCurrent() {
    service.sync()
  }

  function firstInteractiveSection() {
    if (root.service.namespaces.length > 0) return "active"
    if (root.service.routes.length > 0) return "favourites"
    return "launch"
  }

  function moveCursor(dx, dy) {
    root.cursorActive = true
    if (dy === 0) return

    if (root.cursorSection === "header") {
      if (dy > 0) {
        root.cursorSection = root.firstInteractiveSection()
        root.cursorIndex = 0
      }
      return
    }

    if (root.cursorSection === "active") {
      var activeLast = root.service.namespaces.length - 1
      if (dy < 0) {
        if (root.cursorIndex > 0) root.cursorIndex--
        else root.cursorSection = "header"
      } else if (root.cursorIndex < activeLast) {
        root.cursorIndex++
      } else {
        root.cursorSection = root.service.routes.length > 0 ? "favourites" : "launch"
        root.cursorIndex = 0
      }
      return
    }

    if (root.cursorSection === "favourites") {
      var favouriteLast = root.service.routes.length - 1
      if (dy < 0) {
        if (root.cursorIndex > 0) root.cursorIndex--
        else if (root.service.namespaces.length > 0) {
          root.cursorSection = "active"
          root.cursorIndex = root.service.namespaces.length - 1
        } else {
          root.cursorSection = "header"
        }
      } else if (root.cursorIndex < favouriteLast) {
        root.cursorIndex++
      } else {
        root.cursorSection = "launch"
        root.cursorIndex = 0
      }
      return
    }

    if (root.cursorSection === "launch" && dy < 0) {
      if (root.service.routes.length > 0) {
        root.cursorSection = "favourites"
        root.cursorIndex = root.service.routes.length - 1
      } else if (root.service.namespaces.length > 0) {
        root.cursorSection = "active"
        root.cursorIndex = root.service.namespaces.length - 1
      } else {
        root.cursorSection = "header"
        root.cursorIndex = 0
      }
    }
  }

  function activateCursor() {
    if (root.cursorSection === "header") {
      root.service.refresh()
    } else if (root.cursorSection === "favourites"
               && root.cursorIndex >= 0 && root.cursorIndex < root.service.routes.length) {
      // Enter loads the favourite into the form; the play button launches.
      root.loadFavouriteIntoForm(root.service.routes[root.cursorIndex])
    } else if (root.cursorSection === "launch") {
      root.launchCurrent()
    }
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  onOpenedChanged: if (root.opened) {
    root.cursorActive = false
    root.cursorSection = "header"
    root.cursorIndex = 0
    root.initializeForm()
    root.refreshApplications()
    root.service.refresh()
    Qt.callLater(function() { keyCatcher.forceActiveFocus() })
  }

  Connections {
    target: root.appLibrary
    function onAppsChanged() {
      root.refreshApplications()
    }
  }

  Timer {
    interval: root.opened
      ? Math.max(2, Number(root.setting("panelPollIntervalSec", 3))) * 1000
      : Math.max(3, Number(root.setting("pollIntervalSec", 10))) * 1000
    running: true
    repeat: true
    onTriggered: root.service.refresh()
  }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.indicatorText
    fontFamily: root.fontFamily
    fontSize: Style.bar.iconFont
    fixedWidth: -1
    fixedHeight: -1
    active: service.activeCount > 0 || service.health === "error"
      || service.health === "dependencies" || service.health === "outdated"
      || service.health === "unhealthy"
    activeColor: service.health === "error" || service.health === "dependencies"
      || service.health === "outdated" || service.health === "unhealthy"
      ? root.urgent : Color.accent
    foreground: service.health === "missing" ? Qt.darker(root.foreground, 1.5) : root.foreground
    tooltipText: root.tooltipText
    onPressed: function(buttonCode) {
      if (buttonCode === Qt.MiddleButton) root.service.refresh()
      else if (buttonCode === Qt.RightButton) root.service.refresh()
      else root.toggle()
    }
  }

  // Corner resize grip. Dragging adjusts the panel's manual size; the
  // KeyboardPanel re-anchors the card from bar side + size, so the fixed
  // edge stays glued to the bar whichever corner is dragged. Double-click
  // returns to auto-size.
  component ResizeCorner: MouseArea {
    id: grip

    property var targetPanel: null
    property string corner: "bottomRight"
    property point lastGlobal: Qt.point(0, 0)
    property real startWidth: 0
    property real startHeight: 0

    width: Style.space(16)
    height: Style.space(16)
    z: 100
    hoverEnabled: true
    acceptedButtons: Qt.LeftButton
    cursorShape: corner === "topLeft" || corner === "bottomRight"
      ? Qt.SizeFDiagCursor : Qt.SizeBDiagCursor

    // Declarative placement hugging the content corners (no imperative
    // anchors, so reparenting through the panel's default alias is safe).
    x: corner.indexOf("Left") >= 0 ? -Style.space(4) : parent.width - width + Style.space(4)
    y: corner.indexOf("top") === 0 ? -Style.space(4) : parent.height - height + Style.space(4)

    onPressed: function(mouse) {
      // Window-space coordinates (mapToItem(null)) are stable while the
      // card moves under the pointer.
      lastGlobal = mapToItem(null, mouse.x, mouse.y)
      startWidth = targetPanel.contentWidth
      startHeight = targetPanel.contentHeight
    }

    onPositionChanged: function(mouse) {
      if (!pressed || !targetPanel) return
      var global = mapToItem(null, mouse.x, mouse.y)
      var dx = global.x - lastGlobal.x
      var dy = global.y - lastGlobal.y
      lastGlobal = global

      var minW = root.minPanelWidth
      var minH = root.minPanelHeight
      var maxW = Math.max(minW, targetPanel.availableCardWidth)
      var maxH = Math.max(minH, targetPanel.availableCardHeight)
      var w = corner.indexOf("Right") >= 0 ? startWidth + dx : startWidth - dx
      var h = corner.indexOf("bottom") === 0 ? startHeight + dy : startHeight - dy
      root.manualPanelWidth = Math.round(Math.min(maxW, Math.max(minW, w)))
      root.manualPanelHeight = Math.round(Math.min(maxH, Math.max(minH, h)))
    }

    onDoubleClicked: {
      root.manualPanelWidth = 0
      root.manualPanelHeight = 0
    }

    // Diagonal grip dots; mirrored for the other diagonal.
    Item {
      anchors.centerIn: parent
      width: Style.space(12)
      height: Style.space(12)
      rotation: corner === "topRight" || corner === "bottomLeft" ? 90 : 0
      opacity: grip.containsMouse ? 0.85 : 0.35

      Behavior on opacity {
        NumberAnimation { duration: 100 }
      }

      Repeater {
        model: 3
        Rectangle {
          required property int index
          x: Style.space(1) + index * Style.space(3.5)
          y: Style.space(1) + index * Style.space(3.5)
          width: Style.space(2)
          height: Style.space(2)
          radius: 1
          color: root.foreground
        }
      }
    }
  }

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: keyCatcher
    contentWidth: root.effectivePanelWidth()
    contentHeight: root.effectivePanelHeight(column.implicitHeight)

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      blocked: appPicker.popupOpen || providerPicker.popupOpen || protocolPicker.popupOpen
        || serverPicker.popupOpen || customCommandField.activeFocus
      onMoveRequested: function(dx, dy) {
        if (!root.cursorActive) root.cursorActive = true
        else root.moveCursor(dx, dy)
      }
      onActivateRequested: if (root.cursorActive) root.activateCursor()
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }
      onTextKey: function(t) {
        if (t === "r" || t === "R") root.service.refresh()
        else if (t === "s" || t === "S") root.syncCurrent()
        else if (t === "l" || t === "L") root.launchCurrent()
        else if (t === "e" || t === "E") root.saveCurrentFavourite()
        else if (t === "a" || t === "A") appPicker.open()
        else if (t === "p" || t === "P") providerPicker.open()
        else if ((t === "o" || t === "O") && !root.providerIsCustom) protocolPicker.open()
        else if (t === "x" || t === "X") {
          // Kill the namespace under the cursor (per-app ✕ is mouse-only).
          if (root.cursorSection === "active"
              && root.cursorIndex >= 0 && root.cursorIndex < service.namespaces.length) {
            service.stopNamespace(service.namespaces[root.cursorIndex].name)
          }
        }
        else if (t === "/") {
          if (root.providerIsCustom) chooseConfigButton.clicked()
          else if (root.serverRequired) serverPicker.open()
        }
      }

      Flickable {
        id: panelFlick
        anchors.fill: parent
        contentWidth: width
        contentHeight: column.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        flickableDirection: Flickable.VerticalFlick
        interactive: contentHeight > height
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

        Column {
          id: column
          width: panelFlick.width
          spacing: Style.space(12)

          Item {
            width: parent.width
            implicitHeight: headerColumn.implicitHeight

            Column {
              id: headerColumn
              width: parent.width
              spacing: Style.spacing.xxs

              Row {
                id: headerRow
                width: parent.width
                spacing: Style.spacing.md

                Image {
                  id: logoImage
                  source: Qt.resolvedUrl("assets/badge.png")
                  fillMode: Image.PreserveAspectFit
                  smooth: true
                  mipmap: true
                  asynchronous: true
                  readonly property int pixelHeight: Math.round(Style.font.heading * 1.8)
                  height: pixelHeight
                  width: Math.round(pixelHeight * 636 / 726)
                  anchors.verticalCenter: parent.verticalCenter
                }

                Text {
                  text: "vopono"
                  color: root.foreground
                  font.family: Style.resolvedFontFamily
                  font.pixelSize: Style.font.heading
                  font.bold: true
                  anchors.verticalCenter: parent.verticalCenter
                }

                Item { width: Math.max(0, parent.width - headerRow.children[0].width
                  - headerRow.children[1].width - stateRow.implicitWidth
                  - Style.spacing.md * 3); height: 1 }

                Row {
                  id: stateRow
                  spacing: Style.spacing.xs
                  anchors.verticalCenter: parent.verticalCenter

                  Rectangle {
                    width: Style.space(7)
                    height: width
                    radius: width / 2
                    anchors.verticalCenter: parent.verticalCenter
                    color: service.health === "error" || service.health === "dependencies"
                      || service.health === "outdated" || service.health === "unhealthy"
                      ? root.urgent
                      : (service.health === "active" ? Color.accent : root.foreground)
                  }

                  Text {
                    text: service.stateText
                    color: Qt.darker(root.foreground, 1.25)
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                  }
                }
              }

              Text {
                width: parent.width
                text: "Route applications through VPN namespaces"
                color: Qt.darker(root.foreground, 1.6)
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
              }
            }
          }

          BorderSurface {
            id: notice
            visible: !service.installed || !service.daemonAvailable
              || service.dependencyProblem !== "" || service.versionProblem !== ""
              || service.errorText !== "" || service.connectivityProblem !== ""
            width: parent.width
            implicitHeight: noticeColumn.implicitHeight + Style.spacing.lg * 2
            color: Style.normalFillFor(root.foreground, Color.accent, root.urgent)
            borderSpec: Border.flat(
              (service.errorText !== "" || service.dependencyProblem !== ""
                || service.versionProblem !== "")
                ? root.urgent : Color.accent,
              Style.normalBorderWidth
            )
            radius: Style.cornerRadius

            Column {
              id: noticeColumn
              anchors.fill: parent
              anchors.margins: Style.spacing.lg
              spacing: Style.spacing.xs

              Row {
                width: parent.width
                spacing: Style.spacing.sm

                Text {
                  width: parent.width - noticeActions.implicitWidth - Style.spacing.sm
                  text: !service.installed ? "Vopono is not installed."
                    : (service.versionProblem !== "" ? "Vopono needs updating."
                      : (service.errorText !== "" ? "Vopono reported an error."
                        : (service.dependencyProblem !== "" ? "Missing dependency."
                          : "Vopono daemon isn't running.")))
                  color: root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.body
                  font.bold: true
                  wrapMode: Text.Wrap
                  anchors.verticalCenter: parent.verticalCenter
                }

                Row {
                  id: noticeActions
                  spacing: Style.spacing.xs
                  anchors.verticalCenter: parent.verticalCenter

                  Button {
                    id: diagnoseButton
                    visible: service.installed && service.hasReportedError
                    text: "Diagnose"
                    foreground: root.foreground
                    accent: Color.accent
                    tooltipText: "Collect logs and ask the Omarchy AI agent"
                    onClicked: service.diagnose()
                  }

                  PanelActionButton {
                    iconText: "󰆏"
                    foreground: root.foreground
                    hoverColor: Color.accent
                    tooltipText: "Copy error message"
                    onClicked: root.copyErrorText()
                  }

                  PanelActionButton {
                    iconText: "󰅙"
                    foreground: root.foreground
                    hoverColor: Color.accent
                    tooltipText: "Dismiss and refresh"
                    onClicked: service.dismissErrors()
                  }
                }
              }

              Text {
                visible: !service.installed
                width: parent.width
                text: "Install vopono and make sure it is available on PATH."
                color: Qt.darker(root.foreground, 1.3)
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                wrapMode: Text.Wrap
              }

              Text {
                visible: service.installed && service.dependencyProblem !== ""
                width: parent.width
                text: service.dependencyProblem !== ""
                  ? service.dependencyProblem
                    + ". Install it with: sudo pacman -S "
                    + (service.dependencyProblem.indexOf("wireguard-tools") === 0
                      ? "wireguard-tools" : "openvpn")
                  : ""
                color: Qt.darker(root.foreground, 1.3)
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                wrapMode: Text.Wrap
              }

              Text {
                visible: service.installed && !service.daemonAvailable
                width: parent.width
                text: "The privileged daemon is the main way to run applications through"
                  + " vopono. Enable it with: sudo systemctl enable --now vopono"
                color: Qt.darker(root.foreground, 1.3)
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                wrapMode: Text.Wrap
              }

              Text {
                visible: service.versionProblem !== ""
                width: parent.width
                text: service.versionProblem
                color: Qt.darker(root.foreground, 1.3)
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                wrapMode: Text.Wrap
              }

              Text {
                visible: service.connectivityProblem !== ""
                width: parent.width
                text: service.connectivityProblem
                color: root.urgent
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                wrapMode: Text.Wrap
              }

              Text {
                visible: service.errorText !== ""
                width: parent.width
                text: service.errorText
                color: root.urgent
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                wrapMode: Text.Wrap
              }
            }
          }

          Column {
            id: activeSection
            width: parent.width
            visible: service.namespaces.length > 0
            spacing: Style.space(6)

            PanelSeparator { foreground: root.foreground }
            PanelSectionHeader {
              text: "ACTIVE"
              foreground: root.foreground
              fontFamily: root.fontFamily
            }

            Repeater {
              model: service.namespaces
              delegate: Column {
                id: namespaceRow
                required property var modelData
                required property int index
                property bool rowHovered: false
                width: activeSection.width
                spacing: Style.spacing.xs

                // Hover tracker for the marquee; declared first so the kill
                // buttons above it keep receiving clicks.
                MouseArea {
                  anchors.fill: parent
                  hoverEnabled: true
                  acceptedButtons: Qt.NoButton
                  cursorShape: Qt.PointingHandCursor
                  onEntered: namespaceRow.rowHovered = true
                  onExited: namespaceRow.rowHovered = false
                }

                Row {
                  width: parent.width
                  spacing: Style.spacing.sm

                  Text {
                    text: Parser.countryFlag(modelData.countryCode) !== ""
                      ? Parser.countryFlag(modelData.countryCode) + " "
                        + service.canonicalProviderName(modelData.provider) + " · "
                        + modelData.protocol
                      : service.canonicalProviderName(modelData.provider) + " · "
                        + modelData.protocol
                    color: root.foreground
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.body
                    font.bold: true
                    elide: Text.ElideRight
                  }

                  Item { width: Math.max(0, parent.width - parent.children[0].implicitWidth
                    - uptimeLabel.implicitWidth - killNamespaceButton.implicitWidth
                    - Style.spacing.sm * 3); height: 1 }

                  Text {
                    id: uptimeLabel
                    text: modelData.uptime
                    color: Qt.darker(root.foreground, 1.45)
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                    anchors.verticalCenter: parent.verticalCenter
                  }

                  PanelActionButton {
                    id: killNamespaceButton
                    iconText: "󰐦"
                    foreground: root.foreground
                    hoverColor: root.urgent
                    tooltipText: "Stop all applications and remove this namespace"
                    onClicked: service.stopNamespace(modelData.name)
                  }
                }

                MarqueeText {
                  width: parent.width
                  hovered: namespaceRow.rowHovered
                  color: {
                    var health = service.namespaceHealthFor(modelData.name)
                    return health && !health.connected && health.failures > 0
                      ? root.urgent
                      : Qt.darker(root.foreground, 1.55)
                  }
                  fontFamily: root.fontFamily
                  pixelSize: Style.font.caption
                  onLinkActivated: function(link) {
                    if (link.indexOf("copy:") === 0) root.copyValue(link.slice(5))
                  }
                  text: {
                    var health = service.namespaceHealthFor(modelData.name)
                    var base = (modelData.country !== "" ? modelData.country + " · " : "")
                      + modelData.server
                    // Port summary: automatic forwarding, daemon-forwarded
                    // ports, then --open-ports (AirVPN's manual flow).
                    if (modelData.forwardPort !== "") {
                      base += " · port " + root.link(modelData.forwardPort) + " forwarded"
                    } else if (modelData.forwardedPorts.length > 0) {
                      base += " · ports " + modelData.forwardedPorts.map(root.link).join(", ")
                        + " forwarded"
                    }
                    if (modelData.openPorts.length > 0) {
                      base += " · " + (modelData.openPorts.length === 1 ? "port " : "ports ")
                        + modelData.openPorts.map(root.link).join(", ") + " open"
                    }
                    if (health && !health.connected && health.failures > 0) {
                      base += " · no connectivity"
                    } else if (health && health.connected && health.latencyMs !== null) {
                      base += " · ✓ " + health.latencyMs + " ms"
                    }
                    return base + " · netns " + root.link(modelData.name)
                  }
                }

                Repeater {
                  model: modelData.applications
                  delegate: Row {
                    id: applicationRow
                    required property var modelData
                    width: parent.width
                    spacing: Style.spacing.sm

                    Text {
                      textFormat: Text.StyledText
                      linkColor: root.foreground
                      onLinkActivated: function(link) {
                        if (link.indexOf("copy:") === 0) root.copyValue(link.slice(5))
                      }
                      HoverHandler { cursorShape: Qt.PointingHandCursor }
                      text: "• " + Parser.commandLabel(modelData.command)
                        + (Number(modelData.pid) > 0
                          ? " (" + root.link(modelData.pid) + ")" : "")
                      color: root.foreground
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.body
                      elide: Text.ElideRight
                      width: parent.width - appUptime.implicitWidth - killAppButton.implicitWidth
                        - parent.spacing * 2
                    }

                    Text {
                      id: appUptime
                      text: modelData.uptime
                      color: Qt.darker(root.foreground, 1.45)
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                      anchors.verticalCenter: parent.verticalCenter
                    }

                    PanelActionButton {
                      id: killAppButton
                      iconText: "󰅙"
                      foreground: root.foreground
                      hoverColor: root.urgent
                      tooltipText: Number(modelData.pid) > 0
                        ? "Kill process " + modelData.pid : "Kill process"
                      enabled: Number(modelData.pid) > 0
                      onClicked: service.stopApplication(modelData.pid)
                    }
                  }
                }
              }
            }
          }

          Column {
            id: emptyActiveSection
            width: parent.width
            visible: service.namespaces.length === 0
            spacing: Style.space(6)

            PanelSeparator { foreground: root.foreground }
            PanelSectionHeader {
              text: "ACTIVE"
              foreground: root.foreground
              fontFamily: root.fontFamily
            }
            Text {
              width: parent.width
              text: "No applications are currently using a VPN."
              color: Qt.darker(root.foreground, 1.35)
              font.family: root.fontFamily
              font.pixelSize: Style.font.body
              wrapMode: Text.Wrap
            }
          }

          Column {
            id: favouritesSection
            width: parent.width
            visible: service.routes.length > 0
            spacing: Style.space(6)

            PanelSeparator { foreground: root.foreground }
            PanelSectionHeader {
              text: "FAVOURITES"
              foreground: root.foreground
              fontFamily: root.fontFamily
            }

            Repeater {
              model: service.routes
              delegate: CursorSurface {
                id: favouriteRow
                required property var modelData
                required property int index
                property bool rowHovered: false
                width: favouritesSection.width
                implicitHeight: favouriteColumn.implicitHeight + Style.spacing.md * 2
                hasCursor: root.cursorActive && root.cursorSection === "favourites"
                  && root.cursorIndex === index
                foreground: root.foreground
                accent: Color.accent

                // Declared before the action buttons so they stack above it
                // and receive their own clicks.
                MouseArea {
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onEntered: {
                    favouriteRow.rowHovered = true
                    root.cursorActive = true
                    root.cursorSection = "favourites"
                    root.cursorIndex = index
                  }
                  onExited: favouriteRow.rowHovered = false
                  onClicked: root.loadFavouriteIntoForm(modelData)
                }

                Column {
                  id: favouriteColumn
                  anchors.left: parent.left
                  anchors.right: favouriteActions.left
                  anchors.verticalCenter: parent.verticalCenter
                  anchors.leftMargin: Style.spacing.md
                  anchors.rightMargin: Style.spacing.sm
                  spacing: Style.spacing.xxs

                  MarqueeText {
                    width: parent.width
                    text: modelData.name
                    hovered: favouriteRow.rowHovered
                    color: root.foreground
                    fontFamily: root.fontFamily
                    pixelSize: Style.font.body
                    onLinkActivated: function(link) {
                      if (link.indexOf("copy:") === 0) root.copyValue(link.slice(5))
                    }
                  }

                  MarqueeText {
                    width: parent.width
                    text: (modelData.provider === "Custom"
                        ? "Custom · " + modelData.customConfig
                        : service.canonicalProviderName(modelData.provider) + " · "
                          + modelData.server + " · "
                          + Parser.protocolLabel(modelData.protocol))
                      + (modelData.forwardingEnabled
                        ? (modelData.forwardPort > 0 && modelData.provider !== "Custom"
                          ? " · port " + root.link(modelData.forwardPort) + " forwarded"
                          : " · port forwarding")
                        : "")
                    hovered: favouriteRow.rowHovered
                    color: Qt.darker(root.foreground, 1.4)
                    fontFamily: root.fontFamily
                    pixelSize: Style.font.caption
                    onLinkActivated: function(link) {
                      if (link.indexOf("copy:") === 0) root.copyValue(link.slice(5))
                    }
                  }
                }

                Row {
                  id: favouriteActions
                  anchors.right: parent.right
                  anchors.rightMargin: Style.spacing.md
                  anchors.verticalCenter: parent.verticalCenter
                  spacing: Style.spacing.xs

                  PanelActionButton {
                    iconText: "▶"
                    foreground: root.foreground
                    hoverColor: Color.accent
                    tooltipText: "Launch"
                    hasCursor: root.cursorActive && root.cursorSection === "favourites"
                      && root.cursorIndex === index
                    onClicked: root.launchRoute(modelData)
                  }

                  PanelActionButton {
                    iconText: "󰆴"
                    foreground: root.foreground
                    hoverColor: root.urgent
                    tooltipText: "Remove favourite"
                    hasCursor: root.cursorActive && root.cursorSection === "favourites"
                      && root.cursorIndex === index
                    onClicked: {
                      service.removeRoute(index)
                      if (root.cursorSection === "favourites"
                          && root.cursorIndex >= service.routes.length) {
                        root.cursorIndex = Math.max(0, service.routes.length - 1)
                      }
                    }
                  }
                }
              }
            }
          }

          Column {
            id: formSection
            width: parent.width
            spacing: Style.space(8)

            PanelSeparator { foreground: root.foreground }
            PanelSectionHeader {
              text: "RUN THROUGH VPN"
              foreground: root.foreground
              fontFamily: root.fontFamily
            }

            SearchableDropdown {
              id: appPicker
              width: parent.width
              label: "Application"
              options: root.applicationOptions
              value: root.selectedAppId
              foreground: Color.popups.text
              fontFamily: root.fontFamily
              onChanged: root.selectApplication(value)
            }

            TextField {
              id: customCommandField
              visible: root.selectedAppId === "__custom__"
              width: parent.width
              placeholderText: "firefox --private-window"
              foreground: root.foreground
              accent: Color.accent
              text: root.selectedCommand
              onTextChanged: {
                if (root.selectedAppId === "__custom__") root.selectedCommand = text
              }
              Keys.onPressed: function(event) {
                if (event.key === Qt.Key_Escape) {
                  root.close()
                  event.accepted = true
                }
              }
            }

            SearchableDropdown {
              id: providerPicker
              width: parent.width
              label: "Provider"
              options: service.providerOptions
              value: root.selectedProvider
              foreground: Color.popups.text
              fontFamily: root.fontFamily
              onChanged: root.selectProvider(value)
            }

            SearchableDropdown {
              id: protocolPicker
              visible: !root.providerIsCustom && root.protocolOptions.length > 0
              width: parent.width
              label: "Protocol"
              options: root.protocolOptions
              value: root.selectedProtocol
              foreground: Color.popups.text
              fontFamily: root.fontFamily
              onChanged: root.selectProtocol(value)
            }

            Text {
              visible: root.providerIsCustom
              width: parent.width
              text: "Protocol is detected from the config file."
              color: Qt.darker(root.foreground, 1.5)
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              wrapMode: Text.Wrap
            }

            Row {
              width: parent.width
              spacing: Style.spacing.sm
              visible: root.serverRequired

              SearchableDropdown {
                id: serverPicker
                width: parent.width
                label: "Server"
                options: service.servers
                value: root.selectedServer
                placeholderText: "Search synced configs…"
                emptyText: service.serversLoading ? "Loading…" : "No synced configs"
                foreground: Color.popups.text
                fontFamily: root.fontFamily
                onChanged: {
                  root.selectedServer = value
                  root.favouriteSaved = false
                }
              }
            }

            Column {
              width: parent.width
              spacing: Style.spacing.xxs
              visible: root.providerIsCustom

              Button {
                id: chooseConfigButton
                text: service.pickingCustomConfig ? "Choosing…" : "Choose config file…"
                foreground: root.foreground
                accent: Color.accent
                onClicked: service.chooseCustomConfig()
              }

              Text {
                width: parent.width
                text: service.customConfigPath === ""
                  ? "Pick a WireGuard .conf or OpenVPN .ovpn file."
                  : Parser.commandLabel(service.customConfigPath)
                    + (service.customConfigProtocol !== ""
                      ? " · " + Parser.protocolLabel(service.customConfigProtocol)
                      : "")
                color: Qt.darker(root.foreground, 1.5)
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                elide: Text.ElideMiddle
              }
            }

            Toggle {
              width: parent.width
              visible: root.providerHasForwarding
              label: "Port forwarding"
              description: root.providerForwardingAutomatic
                ? root.selectedProvider + " manages the forwarded port automatically."
                : (root.selectedProvider.toLowerCase() === "airvpn"
                  ? "Open your own forwarded port through the tunnel"
                    + " (add it at airvpn.org/ports first)."
                  : "Open a specific port through the tunnel.")
              checked: root.selectedForwarding
              hasCursor: root.cursorActive && root.cursorSection === "launch"
              foreground: Color.popups.text
              accent: Color.accent
              fontFamily: root.fontFamily
              onClicked: {
                root.selectedForwarding = !root.selectedForwarding
                root.favouriteSaved = false
              }
            }

            NumberField {
              width: parent.width
              visible: root.providerHasForwarding && root.selectedForwarding
                && !root.providerForwardingAutomatic
              label: "Port to forward (1–65535)"
              value: root.selectedForwardPort
              from: 0
              to: 65535
              foreground: Color.popups.text
              accent: Color.accent
              fontFamily: root.fontFamily
              // Plain digits: the default locale would render 47951 as "47,951".
              field.locale: Qt.locale("C")
              onModified: function(value) {
                root.selectedForwardPort = value
                root.favouriteSaved = false
              }
            }

            Text {
              width: parent.width
              visible: root.providerHasForwarding && root.selectedForwarding
                && !root.providerForwardingAutomatic
                && root.selectedProvider.toLowerCase() === "airvpn"
              text: "The port must first be added in your AirVPN panel:"
              color: Qt.darker(root.foreground, 1.5)
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              wrapMode: Text.Wrap
            }

            Text {
              width: parent.width
              visible: root.providerHasForwarding && root.selectedForwarding
                && !root.providerForwardingAutomatic
                && root.selectedProvider.toLowerCase() === "airvpn"
              text: "https://airvpn.org/ports/ ↗"
              color: Color.accent
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption

              MouseArea {
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: Qt.openUrlExternally("https://airvpn.org/ports/")
              }
            }

            Text {
              width: parent.width
              visible: !root.providerIsCustom && root.serverRequired
                && (service.serverError !== "" || (service.servers.length > 0 && !service.serversLoading))
              text: service.serverError !== ""
                ? service.serverError + " Use Sync to fetch provider configs."
                : (service.serversLoading
                  ? "Loading synced server configs…"
                  : service.servers.length + " synced server configs.")
              color: service.serverError !== "" ? root.urgent : Qt.darker(root.foreground, 1.5)
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              wrapMode: Text.Wrap
            }

            Row {
              width: parent.width
              spacing: Style.spacing.sm
              anchors.right: parent.right
              layoutDirection: Qt.RightToLeft

              Button {
                id: launchButton
                text: service.launching ? "Launching…" : "Launch"
                iconText: service.launching ? "…" : "▶"
                iconSpinning: service.launching
                foreground: root.foreground
                accent: Color.accent
                active: root.cursorActive && root.cursorSection === "launch"
                enabled: root.formValid && !service.launching
                focusable: true
                onClicked: root.launchCurrent()
              }

              Button {
                id: saveButton
                text: root.favouriteSaved ? "Saved ✓" : "Save"
                foreground: root.foreground
                accent: Color.accent
                enabled: root.formValid
                tooltipText: "Add to favourites for quick launching"
                onClicked: root.saveCurrentFavourite()
              }

              Button {
                id: syncButton
                text: service.awaitingSync ? "Syncing…" : "Sync"
                foreground: root.foreground
                accent: Color.accent
                enabled: !service.awaitingSync && service.installed
                tooltipText: "Run vopono sync in a terminal — choose providers in its TUI"
                onClicked: root.syncCurrent()
              }
            }

            Text {
              width: parent.width
              // Launch feedback, including the port vopono obtained for
              // automatic-forwarding providers (PIA, AzireVPN…).
              visible: service.lastLaunchReport !== null
              textFormat: Text.StyledText
              linkColor: Qt.darker(root.foreground, 1.4)
              onLinkActivated: function(link) {
                if (link.indexOf("copy:") === 0) root.copyValue(link.slice(5))
              }
              HoverHandler { cursorShape: Qt.PointingHandCursor }
              text: {
                var report = service.lastLaunchReport
                if (!report) return ""
                var line = "▶ " + report.appLabel + " → " + root.link(report.namespace)
                if (Number(report.pid) > 0) line += " · PID " + root.link(report.pid)
                if (report.forwardedPort !== "") {
                  line += " · forwarded port " + root.link(report.forwardedPort)
                }
                return line
              }
              color: Qt.darker(root.foreground, 1.4)
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              elide: Text.ElideRight
            }
          }
        }
      }

      // Corner resize grips removed: layer-shell panels don't support
      // client-driven resize here.
    }
  }
}
