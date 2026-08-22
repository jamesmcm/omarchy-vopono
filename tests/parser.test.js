const assert = require("node:assert/strict")
const parser = require("../VoponoParser.js")
const desktop = require("../DesktopEntries.js")

// --- legacy TSV parsing -----------------------------------------------------

const namespaces = [
  "namespace\tprovider\tprotocol\tnum_applications\tuptime",
  "vo_mu_se\tMullvad\tWireguard\t2\t12m",
].join("\n")
const applications = [
  "namespace\tprovider\tprotocol\tapplication\tuptime",
  "vo_mu_se\tMullvad\tWireguard\tfirefox --private-window\t12m",
  "vo_mu_se\tMullvad\tWireguard\tsteam\t4m",
].join("\n")

assert.deepEqual(parser.mergeStatus(namespaces, applications), [{
  name: "vo_mu_se",
  provider: "Mullvad",
  protocol: "Wireguard",
  server: "",
  countryCode: "",
  country: "",
  uptime: "12m",
  applications: [
    { id: "", pid: null, command: "firefox --private-window", uptime: "12m" },
    { id: "", pid: null, command: "steam", uptime: "4m" },
  ],
}])

// Indented sub-rows (`vopono list namespaces` app details) must not be
// mistaken for extra namespaces — this was the double-counting bug.
const realWorldNamespaces = [
  "namespace\tprovider\tprotocol\tapplications\tuptime",
  "vo_ar_romania\tairvpn\twireguard\t1\t1h2m28s",
  "  app 26933\tfirefox-developer-edition\t1h2m28s",
].join("\n")

const parsedLegacy = parser.parseNamespaces(realWorldNamespaces)
assert.equal(parsedLegacy.length, 1)
assert.equal(parsedLegacy[0].name, "vo_ar_romania")
assert.equal(parsedLegacy[0].applicationCount, 1)

// --- status --json ----------------------------------------------------------

const statusDocument = parser.parseStatusDocument(JSON.stringify({
  version: 1,
  daemon: {
    available: true,
    pid: 15338,
    socket: "/run/vopono.sock",
    version: "0.10.21",
    compatible: true,
  },
  namespaces: [
    {
      id: "vo_ar_romania",
      provider: "airvpn",
      protocol: "wireguard",
      server: {
        id: "romania-ro-canes",
        aliases: ["canes", "ro", "romania", "romania-ro-canes"],
        country_code: "ro",
        country: "Romania",
        hostname: "86.105.9.66:1637",
        config_file: "/home/james/.config/vopono/air/wireguard/romania-ro-canes.conf",
      },
      created_at: "2026-08-22T18:48:38Z",
      uptime_seconds: 3318,
      applications: [
        {
          id: "26933",
          pid: 26933,
          command: "firefox-developer-edition",
          argv: ["firefox-developer-edition"],
          started_at: "2026-08-22T18:48:38Z",
          uptime_seconds: 3318,
        },
      ],
      port_forwarding: null,
      open_ports: [],
      forwarded_ports: [],
    },
  ],
}))

assert.equal(statusDocument.daemonAvailable, true)
assert.equal(statusDocument.daemonVersion, "0.10.21")
assert.equal(statusDocument.namespaces.length, 1)
const namespace = statusDocument.namespaces[0]
assert.equal(namespace.name, "vo_ar_romania")
assert.equal(namespace.provider, "airvpn")
assert.equal(namespace.protocol, "wireguard")
assert.equal(namespace.server, "romania-ro-canes")
assert.equal(namespace.countryCode, "ro")
assert.equal(namespace.country, "Romania")
assert.equal(namespace.uptime, "55m 18s")
assert.equal(namespace.applications.length, 1)
assert.deepEqual(namespace.applications[0], {
  id: "26933",
  pid: 26933,
  command: "firefox-developer-edition",
  uptime: "55m 18s",
})

// Unavailable daemon is not an error and yields no namespaces.
const unavailable = parser.parseStatusDocument(JSON.stringify({
  version: 1,
  daemon: { available: false, pid: null, socket: "/run/vopono.sock", version: null, compatible: false },
  namespaces: [],
}))
assert.equal(unavailable.daemonAvailable, false)
assert.equal(unavailable.namespaces.length, 0)

// Garbage never throws.
assert.equal(parser.parseStatusDocument("not json").daemonAvailable, false)

// --- providers --json -------------------------------------------------------

const providers = parser.parseProviders(JSON.stringify({
  version: 1,
  providers: [
    { id: "privateinternetaccess", name: "Private Internet Access", protocols: ["openvpn", "wireguard"], sync_supported: true, requires_auth: true, port_forwarding: true, port_forwarding_automatic: true, configured: false, last_sync: null, server_count: 0 },
    { id: "mullvad", name: "Mullvad", protocols: ["wireguard"], sync_supported: true, requires_auth: true, port_forwarding: false, port_forwarding_automatic: false, configured: false, last_sync: null, server_count: 0 },
    { id: "airvpn", name: "AirVPN", protocols: ["openvpn", "wireguard"], sync_supported: true, requires_auth: true, port_forwarding: true, port_forwarding_automatic: false, configured: true, last_sync: "2026-08-22T18:45:35.601203482+00:00", server_count: 514 },
    { id: "mozillavpn", name: "Mozilla VPN", protocols: ["wireguard"], sync_supported: true, requires_auth: true, port_forwarding: false, port_forwarding_automatic: false, configured: true, last_sync: "2026-08-01T00:00:00+00:00", server_count: 12 },
  ],
}))

// Only synced providers survive; ids map to vopono exec enum casing.
assert.deepEqual(providers.map(function(provider) { return provider.value }), ["AirVPN", "MozillaVPN"])
const airvpn = providers[0]
assert.equal(airvpn.label, "AirVPN")
assert.deepEqual(airvpn.protocols.map(function(protocol) { return protocol.value }), ["OpenVpn", "Wireguard"])
assert.equal(airvpn.serverCount, 514)

// --- servers --json ---------------------------------------------------------

const servers = parser.parseServers(JSON.stringify({
  version: 1,
  provider: "AirVPN",
  servers: [
    { id: "sweden-se-anke", protocol: "wireguard", country_code: "se", country: "Sweden", aliases: [], hostname: "185.213.154.66:1637", config_file: "/x/sweden-se-anke.conf" },
    { id: "austria-at-alderamin", protocol: "wireguard", country_code: "at", country: "Austria", aliases: [], hostname: "185.9.19.106:1637", config_file: "/x/austria-at-alderamin.conf" },
    { id: "austria-at-beemim", protocol: "wireguard", country_code: "at", country: "Austria", aliases: [], hostname: "37.120.155.178:1637", config_file: "/x/austria-at-beemim.conf" },
  ],
}))

assert.equal(servers.length, 3)
// Sorted by label; flags derived from country codes.
assert.equal(servers[0].label, "🇦🇹 austria-at-alderamin")
assert.equal(servers[1].label, "🇦🇹 austria-at-beemim")
assert.equal(servers[2].label, "🇸🇪 sweden-se-anke")
assert.equal(servers[2].countryCode, "se")
assert.ok(servers[2].description.includes("Sweden"))

// Legacy TSV shape still parses.
const tsvServers = parser.parseServers([
  "provider\tprotocol\tcountry_code\tcountry\thostname\tconfig_file",
  "Mullvad\twireguard\tse\tSweden\t1.2.3.4\tse-sto-wg-001.conf",
  "Mullvad\twireguard\tse\tSweden\t5.6.7.8\tse-got-wg-002.conf",
].join("\n"))
assert.deepEqual(tsvServers.map(function(server) { return server.value }),
  ["se-got-wg-002", "se-sto-wg-001"])
assert.equal(tsvServers[0].label, "🇸🇪 se-got-wg-002")

// --- flags, durations, detection --------------------------------------------

assert.equal(parser.countryFlag("se"), "🇸🇪")
assert.equal(parser.countryFlag("RO"), "🇷🇴")
assert.equal(parser.countryFlag(""), "")
assert.equal(parser.countryFlag("s"), "")
assert.equal(parser.formatDuration(3318), "55m 18s")
assert.equal(parser.formatDuration(90000), "1d 1h")
assert.equal(parser.formatDuration(59), "59s")
assert.equal(parser.formatDuration(0), "")
assert.equal(parser.protocolLabel("OpenVpn"), "OpenVPN")
assert.equal(parser.protocolLabel("Wireguard"), "WireGuard")

assert.equal(parser.detectConfigProtocol("[Interface]\nPrivateKey = abc\nAddress = 10.0.0.2/32"), "Wireguard")
assert.equal(parser.detectConfigProtocol("[Interface]\nPrivateKey = abc\nJc = 4\nH1 = 1"), "AmneziaWG")
assert.equal(parser.detectConfigProtocol("client\ndev tun\nproto udp\nremote vpn.example.com 1194\n<ca>\n-----BEGIN CERT-----"), "OpenVpn")
assert.equal(parser.detectConfigProtocol("# just some shell script\n"), "")

// --- browser single-instance guard ------------------------------------------

assert.equal(parser.browserComm("/usr/bin/firefox --private-window"), "firefox")
assert.equal(parser.browserComm("chromium"), "chromium")
assert.equal(parser.browserComm("'google-chrome-stable' --flag"), "google-chrome-stable")
assert.equal(parser.browserComm("firefox-developer-edition"), "firefox-developer-edition")
assert.equal(parser.browserComm("kate file.txt"), "")

// --- misc -------------------------------------------------------------------

assert.equal(parser.commandLabel("/usr/bin/firefox --private-window"), "firefox")
assert.equal(parser.booleanValue("yes", false), true)
assert.equal(parser.booleanValue("off", true), false)

const desktopEntry = desktop.parseDesktopEntry(
  "[Desktop Entry]\n"
  + "Type=Application\n"
  + "Name=Firefox\n"
  + "Exec=/usr/lib/firefox/firefox --new-window %u\n"
  + "Icon=firefox\n"
)
assert.equal(desktopEntry.name, "Firefox")
assert.equal(desktopEntry.command, "'/usr/lib/firefox/firefox' '--new-window'")
assert.equal(desktop.parseDesktopEntry(
  "[Desktop Entry]\n"
  + "Name=Hidden\n"
  + "Exec=hidden\n"
  + "NoDisplay=true\n"
), null)

console.log("parser and desktop-entry tests passed")
