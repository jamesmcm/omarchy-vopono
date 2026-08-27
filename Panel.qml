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
  property bool manualServer: false
  property bool routeSaved: false

  property bool cursorActive: false
  property string cursorSection: "header"
  property int cursorIndex: 0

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
  readonly property bool serverRequired: service.requiresServer(root.selectedProvider, root.selectedProtocol)
  readonly property bool formValid: service.ready
    && root.selectedCommand.trim() !== ""
    && root.selectedProvider.trim() !== ""
    && root.selectedProtocol.trim() !== ""
    && (!root.serverRequired || root.selectedServer.trim() !== "")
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
      for (var j = 0; j < namespace.applications.length && shown < 4; j++) {
        var application = namespace.applications[j]
        lines.push(Parser.commandLabel(application.command)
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
    root.routeSaved = false
  }

  function resetServerInput() {
    root.selectedServer = ""
    if (serverField) serverField.text = ""
    if (serverPicker) serverPicker.value = ""
  }

  function initializeForm() {
    if (root.selectedProvider === "") {
      var configuredProvider = String(root.setting("defaultProvider", "Mullvad"))
      root.selectedProvider = configuredProvider
    }
    if (root.selectedProtocol === ""
        || !root.protocolOptions.some(function(option) { return option.value === root.selectedProtocol })) {
      var configuredProtocol = String(root.setting("defaultProtocol", "Wireguard"))
      var protocol = root.protocolOptions.some(function(option) { return option.value === configuredProtocol })
        ? configuredProtocol
        : root.protocolOptions[0].value
      root.selectedProtocol = protocol
    }
    if (root.selectedServer === "") root.selectedServer = String(root.setting("defaultServer", ""))
    root.service.refreshServers(root.selectedProvider, root.selectedProtocol)
  }

  function selectProvider(value) {
    root.selectedProvider = String(value || "")
    var options = root.protocolOptions
    if (!options.some(function(option) { return option.value === root.selectedProtocol }))
      root.selectedProtocol = options.length > 0 ? options[0].value : ""
    root.resetServerInput()
    root.manualServer = false
    root.routeSaved = false
    root.service.refreshServers(root.selectedProvider, root.selectedProtocol)
  }

  function selectProtocol(value) {
    root.selectedProtocol = String(value || "")
    root.resetServerInput()
    root.manualServer = false
    root.routeSaved = false
    root.service.refreshServers(root.selectedProvider, root.selectedProtocol)
  }

  function launchCurrent() {
    if (!root.formValid) {
      if (!service.ready) service.lastError = "Start the vopono daemon before launching applications."
      else if (root.selectedCommand.trim() === "") service.lastError = "Choose an application or enter a custom command."
      else if (root.serverRequired && root.selectedServer.trim() === "")
        service.lastError = "Enter a server prefix or choose a synced server."
      return
    }
    root.service.launch(
      root.selectedCommand,
      root.selectedAppName,
      root.selectedProvider,
      root.selectedProtocol,
      root.selectedServer
    )
  }

  function saveCurrentRoute() {
    if (!root.formValid) return
    var routeName = root.selectedAppName
      + (root.selectedServer.trim() !== "" ? " · " + root.selectedServer.trim() : "")
    root.routeSaved = root.service.addRoute({
      name: routeName,
      desktopId: root.selectedAppId === "__custom__" ? "" : root.selectedAppId,
      command: root.selectedCommand,
      provider: root.selectedProvider,
      protocol: root.selectedProtocol,
      server: root.selectedServer
    })
  }

  function launchRoute(route) {
    if (!route) return
    root.service.launchRoute(route)
  }

  function firstInteractiveSection() {
    if (root.service.namespaces.length > 0) return "active"
    if (root.service.routes.length > 0) return "routes"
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
        root.cursorSection = root.service.routes.length > 0 ? "routes" : "launch"
        root.cursorIndex = 0
      }
      return
    }

    if (root.cursorSection === "routes") {
      var routeLast = root.service.routes.length - 1
      if (dy < 0) {
        if (root.cursorIndex > 0) root.cursorIndex--
        else if (root.service.namespaces.length > 0) {
          root.cursorSection = "active"
          root.cursorIndex = root.service.namespaces.length - 1
        } else {
          root.cursorSection = "header"
        }
      } else if (root.cursorIndex < routeLast) {
        root.cursorIndex++
      } else {
        root.cursorSection = "launch"
        root.cursorIndex = 0
      }
      return
    }

    if (root.cursorSection === "launch" && dy < 0) {
      if (root.service.routes.length > 0) {
        root.cursorSection = "routes"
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
    } else if (root.cursorSection === "routes"
               && root.cursorIndex >= 0 && root.cursorIndex < root.service.routes.length) {
      root.launchRoute(root.service.routes[root.cursorIndex])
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
    active: service.activeCount > 0 || service.state === "error"
    activeColor: service.state === "error" ? root.urgent : Color.accent
    foreground: service.state === "missing" ? Qt.darker(root.foreground, 1.5) : root.foreground
    tooltipText: root.tooltipText
    onPressed: function(buttonCode) {
      if (buttonCode === Qt.MiddleButton) root.service.refresh()
      else if (buttonCode === Qt.RightButton) root.service.refresh()
      else root.toggle()
    }
  }

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: keyCatcher
    contentWidth: panel.fittedContentWidth(Style.space(390))
    contentHeight: panel.fittedContentHeight(column.implicitHeight, Style.space(680))

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      blocked: appPicker.popupOpen || providerPicker.popupOpen || protocolPicker.popupOpen
        || serverPicker.popupOpen || serverField.activeFocus || customCommandField.activeFocus
      onMoveRequested: function(dx, dy) {
        if (!root.cursorActive) root.cursorActive = true
        else root.moveCursor(dx, dy)
      }
      onActivateRequested: if (root.cursorActive) root.activateCursor()
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }
      onTextKey: function(t) {
        if (t === "r" || t === "R") root.service.refresh()
        else if (t === "s" || t === "S") root.service.sync(root.selectedProvider, root.selectedProtocol)
        else if (t === "l" || t === "L") root.launchCurrent()
        else if (t === "e" || t === "E") root.saveCurrentRoute()
        else if (t === "a" || t === "A") appPicker.open()
        else if (t === "p" || t === "P") providerPicker.open()
        else if (t === "o" || t === "O") protocolPicker.open()
        else if (t === "/") serverField.forceActiveFocus()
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
            implicitHeight: headerRow.implicitHeight

            Row {
              id: headerRow
              width: parent.width
              spacing: Style.spacing.md

              Text {
                text: service.version !== "" ? "Vopono " + service.version : "Vopono"
                color: root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.heading
                font.bold: true
              }

              Item { width: Math.max(0, parent.width - headerRow.children[0].width
                - stateRow.implicitWidth - refreshButton.implicitWidth - Style.spacing.md * 3); height: 1 }

              Row {
                id: stateRow
                spacing: Style.spacing.xs
                anchors.verticalCenter: parent.verticalCenter

                Rectangle {
                  width: Style.space(7)
                  height: width
                  radius: width / 2
                  anchors.verticalCenter: parent.verticalCenter
                  color: service.state === "error" ? root.urgent
                    : (service.state === "active" ? Color.accent : root.foreground)
                }

                Text {
                  text: service.stateText
                  color: Qt.darker(root.foreground, 1.25)
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                }
              }

              PanelActionButton {
                id: refreshButton
                iconText: "↻"
                foreground: root.foreground
                hoverColor: Color.accent
                tooltipText: "Refresh status (r)"
                enabled: !service.refreshing
                anchors.verticalCenter: parent.verticalCenter
                onClicked: service.refresh()
              }
            }
          }

          BorderSurface {
            id: notice
            visible: !service.installed || !service.daemonAvailable
              || service.errorText !== "" || service.versionMismatch || service.toolsMissing
            width: parent.width
            implicitHeight: noticeColumn.implicitHeight + Style.spacing.lg * 2
            color: Style.normalFillFor(root.foreground, Color.accent, root.urgent)
            borderSpec: Border.flat(
              service.errorText !== "" || service.versionMismatch ? root.urgent : Color.accent,
              Style.normalBorderWidth
            )
            radius: Style.cornerRadius

            Column {
              id: noticeColumn
              anchors.fill: parent
              anchors.margins: Style.spacing.lg
              spacing: Style.spacing.xs

              Text {
                width: parent.width
                text: {
                  if (!service.installed) return "Vopono is not installed."
                  if (service.versionMismatch) return "Vopono CLI / daemon version mismatch."
                  if (!service.daemonAvailable) return "Vopono daemon isn't running."
                  if (service.toolsMissing) return "Missing vopono dependencies."
                  return "Vopono reported an error."
                }
                color: root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.body
                font.bold: true
                wrapMode: Text.Wrap
              }

              Text {
                visible: !service.installed
                width: parent.width
                text: "Install vopono, wireguard-tools, and openvpn, and make sure they are on PATH."
                color: Qt.darker(root.foreground, 1.3)
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                wrapMode: Text.Wrap
              }

              Text {
                visible: service.installed && !service.daemonAvailable
                width: parent.width
                text: "Enable it with: sudo systemctl enable --now vopono"
                color: Qt.darker(root.foreground, 1.3)
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                wrapMode: Text.Wrap
              }

              Text {
                visible: service.installed && service.toolsMissing
                width: parent.width
                text: "Install the missing dependencies: " + service.missingToolsText + "."
                color: Qt.darker(root.foreground, 1.3)
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                wrapMode: Text.Wrap
              }

              Text {
                visible: service.installed && service.versionMismatch
                width: parent.width
                text: service.versionMismatchText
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
                required property var modelData
                required property int index
                width: activeSection.width
                spacing: Style.spacing.xs

                Row {
                  width: parent.width
                  spacing: Style.spacing.sm

                  Text {
                    text: modelData.provider + " · " + modelData.protocol
                    color: root.foreground
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.body
                    font.bold: true
                    elide: Text.ElideRight
                  }

                  Text {
                    text: modelData.uptime
                    color: Qt.darker(root.foreground, 1.45)
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                    anchors.verticalCenter: parent.verticalCenter
                  }
                }

                Text {
                  width: parent.width
                  text: modelData.name
                  color: Qt.darker(root.foreground, 1.55)
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  elide: Text.ElideRight
                }

                Repeater {
                  model: modelData.applications
                  delegate: Row {
                    required property var modelData
                    width: parent.width
                    spacing: Style.spacing.sm

                    Text {
                      text: "• " + Parser.commandLabel(modelData.command)
                      color: root.foreground
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.body
                      elide: Text.ElideRight
                    }

                    Text {
                      text: modelData.uptime
                      color: Qt.darker(root.foreground, 1.45)
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                      anchors.verticalCenter: parent.verticalCenter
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
            id: routesSection
            width: parent.width
            visible: service.routes.length > 0
            spacing: Style.space(6)

            PanelSeparator { foreground: root.foreground }
            PanelSectionHeader {
              text: "ROUTES"
              foreground: root.foreground
              fontFamily: root.fontFamily
            }

            Repeater {
              model: service.routes
              delegate: CursorSurface {
                id: routeRow
                required property var modelData
                required property int index
                width: routesSection.width
                implicitHeight: routeColumn.implicitHeight + Style.spacing.md * 2
                hasCursor: root.cursorActive && root.cursorSection === "routes" && root.cursorIndex === index
                foreground: root.foreground
                accent: Color.accent

                Column {
                  id: routeColumn
                  anchors.left: parent.left
                  anchors.right: trail.left
                  anchors.verticalCenter: parent.verticalCenter
                  anchors.leftMargin: Style.spacing.md
                  anchors.rightMargin: Style.spacing.sm
                  spacing: Style.spacing.xxs

                  Text {
                    width: parent.width
                    text: modelData.name
                    color: root.foreground
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.body
                    elide: Text.ElideRight
                  }
                  Text {
                    width: parent.width
                    text: modelData.provider + " · " + modelData.server + " · " + modelData.protocol
                    color: Qt.darker(root.foreground, 1.4)
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                    elide: Text.ElideRight
                  }
                }

                Text {
                  id: trail
                  anchors.right: parent.right
                  anchors.rightMargin: Style.spacing.md
                  anchors.verticalCenter: parent.verticalCenter
                  text: "▶"
                  color: root.cursorActive && root.cursorSection === "routes" && root.cursorIndex === index
                    ? Color.accent : Qt.darker(root.foreground, 1.25)
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                }

                MouseArea {
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onEntered: {
                    root.cursorActive = true
                    root.cursorSection = "routes"
                    root.cursorIndex = index
                  }
                  onClicked: root.launchRoute(modelData)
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
              options: service.providers
              value: root.selectedProvider
              foreground: Color.popups.text
              fontFamily: root.fontFamily
              onChanged: root.selectProvider(value)
            }

            SearchableDropdown {
              id: protocolPicker
              width: parent.width
              label: "Protocol"
              options: root.protocolOptions
              value: root.selectedProtocol
              foreground: Color.popups.text
              fontFamily: root.fontFamily
              onChanged: root.selectProtocol(value)
            }

            Row {
              width: parent.width
              spacing: Style.spacing.sm
              visible: root.serverRequired

              SearchableDropdown {
                id: serverPicker
                visible: service.servers.length > 0 && !root.manualServer
                width: parent.width - manualServerButton.implicitWidth - Style.spacing.sm
                label: "Server"
                options: service.servers
                value: root.selectedServer
                foreground: Color.popups.text
                fontFamily: root.fontFamily
                onChanged: root.selectedServer = value
              }

              TextField {
                id: serverField
                visible: service.servers.length === 0 || root.manualServer
                width: parent.width - manualServerButton.implicitWidth - Style.spacing.sm
                placeholderText: "Server prefix, e.g. se or sweden"
                foreground: root.foreground
                accent: Color.accent
                text: root.selectedServer
                onTextChanged: root.selectedServer = text
                Keys.onPressed: function(event) {
                  if (event.key === Qt.Key_Escape) {
                    root.close()
                    event.accepted = true
                  }
                }
              }

              Button {
                id: manualServerButton
                text: service.servers.length > 0 && !root.manualServer ? "Type" : "List"
                foreground: root.foreground
                accent: Color.accent
                tooltipText: service.servers.length > 0 && !root.manualServer
                  ? "Enter a server prefix manually" : "Use synced server configs"
                onClicked: root.manualServer = !root.manualServer
              }
            }

            Row {
              width: parent.width
              spacing: Style.spacing.sm
              visible: root.serverRequired

              Text {
                width: parent.width - loadServersButton.implicitWidth - Style.spacing.sm
                text: service.serversLoading
                  ? "Loading synced server configs…"
                  : (service.serverError !== "" ? service.serverError
                    : (service.servers.length > 0
                      ? service.servers.length + " synced server configs; prefixes are accepted."
                      : "Sync this provider or enter a server prefix manually."))
                color: service.serverError !== "" ? root.urgent : Qt.darker(root.foreground, 1.5)
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                wrapMode: Text.Wrap
              }

              Button {
                id: loadServersButton
                text: "Load"
                foreground: root.foreground
                accent: Color.accent
                enabled: !service.serversLoading
                onClicked: service.refreshServers(root.selectedProvider, root.selectedProtocol)
              }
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
                enabled: root.formValid && !service.launching && !service.syncing
                focusable: true
                onClicked: root.launchCurrent()
              }

              Button {
                id: saveButton
                text: root.routeSaved ? "Saved" : "Save route"
                foreground: root.foreground
                accent: Color.accent
                enabled: root.formValid
                onClicked: root.saveCurrentRoute()
              }

              Button {
                id: syncButton
                text: service.syncing ? "Syncing…" : "Sync"
                foreground: root.foreground
                accent: Color.accent
                enabled: !service.syncing && root.selectedProvider !== ""
                  && root.selectedProtocol !== "" && root.selectedProvider !== "Warp"
                  && root.selectedProtocol !== "Warp"
                tooltipText: "Sync provider configs"
                onClicked: service.sync(root.selectedProvider, root.selectedProtocol)
              }
            }
          }
        }
      }
    }
  }
}
